import AppKit
import SwiftUI

/// Menubar-Item, Menü, periodischer Refresh und Erinnerungen.
@MainActor
final class AppController: NSObject, NSMenuDelegate {
    private static let refreshSeconds = 60

    // Label für Projekte ohne zugeordneten Kunden (eigene Gruppe im Menü)
    private static let noClientLabel = "Ohne Kunde"

    // Nachfrage-Erinnerung: alle 15 Min Laufzeit desselben Timers bzw. im
    // Leerlauf per Notification mit Ping-Ton erinnern.
    private static let reminderSeconds = 15 * 60

    // Feierabend-Nachfragen: sobald die heute getrackte Zeit eine dieser Schwellen
    // überschreitet, einmalig erinnern. Vorrangig vor den anderen Erinnerungen.
    private static let feierabendThresholds = Set([
        WorkStatus.thresholdGreen,  // 6:30
        WorkStatus.thresholdYellow,  // 7:30
        7 * 3600 + 42 * 60,  // 7:42
        8 * 3600,  // 8:00
    ]).sorted()

    private let config = Config.load()
    private let api: SolidtimeAPI
    private let notifier = Notifier()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    /// Klickbereiche der Chips in der aktuell angezeigten Pill
    private var badgeHits: [Badge.Hit] = []
    /// zuletzt gezeigter Pill-Inhalt, für Neuberechnung bei Bildschirmwechsel
    private var badgeContent: (total: String, color: NSColor, chips: [Badge.Chip])?
    /// Abstand zur Notch und Rand des Buttons um das Bild (gemessen: 372 vs. 356)
    private static let notchMargin: CGFloat = 4
    private static let buttonPadding: CGFloat = 16
    /// Owner der Chip-Tooltips; addToolTip hält sie nicht selbst fest
    private var toolTipOwners: [NSString] = []

    /// Favoriten, Kürzel, ausgeblendete Projekte (Fenster „Einstellungen“)
    private let settings = SettingsStore()
    private lazy var settingsWindow = SettingsWindow(store: settings)
    private var favorites: [String] { settings.favorites }

    // Zustand des letzten Refresh (Menü wird beim Öffnen daraus aufgebaut)
    private var today: TodaySummary?
    private var weekTotal: Int?
    private var errorMessage: String?
    private var projects: [ProjectWithClient]?
    private var projectsError: String?
    private var lastStatus: WorkStatus?
    private var isRefreshing = false

    // Erinnerungs-Zustand
    private var reminderEntryId: String?
    private var reminderBucket = 0
    /// Zeitpunkt der nächsten Leerlauf-Erinnerung; nil -> beim nächsten Leerlauf sofort.
    private var idleReminderNext: Date?
    /// bereits gemeldete Feierabend-Schwellen (fallen beim Tageswechsel wieder raus)
    private var feierabendFired = Set<Int>()

    override init() {
        api = SolidtimeAPI(config: config)
        super.init()

        menu.delegate = self
        menu.autoenablesItems = false
        // Ein leeres Menü öffnet macOS per Linksklick nicht – daher sofort befüllen
        rebuildMenu()
        // Kein festes statusItem.menu: Klicks auf Chips starten/stoppen Timer,
        // alle anderen Klicks öffnen das Menü (siehe statusItemClicked)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        notifier.onClick = { [weak self] in self?.openMenu() }
        settings.onChange = { [weak self] in
            self?.renderBadge()
            self?.rebuildMenu()
        }

        // Anderer Bildschirm (z. B. extern ↔ Notch-Display): Pill neu einpassen
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layoutBadge() }
        }

        // Nach dem Aufwachen sofort aktualisieren statt bis zu einer Minute zu warten
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.triggerRefresh() }
        }

        Task { [weak self] in
            while let self {
                await self.refresh()
                try? await Task.sleep(for: .seconds(Self.refreshSeconds))
            }
        }
    }

    private func triggerRefresh(reloadProjects: Bool = false) {
        if reloadProjects { projects = nil }
        Task { await refresh() }
    }

    // MARK: - Refresh

    private func refresh() async {
        guard config.isComplete else {
            setBadge("setup", color: WorkStatus.red.color)
            errorMessage = "URL/Token fehlen"
            rebuildMenu()
            return
        }
        guard !isRefreshing else { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            rebuildMenu()
        }

        if projects == nil {
            do {
                projects = try await api.fetchProjects()
                settings.projects = projects ?? []
                projectsError = nil
            } catch {
                projectsError = "Projekte: Fehler (\(error.localizedDescription))"
            }
        }

        do {
            async let todayResult = api.fetchToday()
            async let weekResult = api.fetchWeekTotal()
            let (today, week) = try await (todayResult, weekResult)
            self.today = today
            weekTotal = week
            errorMessage = nil
            apply(today)
        } catch {
            errorMessage = "Fehler: \(error.localizedDescription)"
            setBadge("!", color: WorkStatus.red.color)
        }
    }

    private func apply(_ today: TodaySummary) {
        let status = WorkStatus(totalSeconds: today.total)
        // Aufwärts-Wechsel erledigt die Feierabend-Nachfrage über die Schwellen;
        // nur Abwärts-Wechsel (z. B. Tageswechsel-Reset) still melden.
        if let lastStatus, status < lastStatus {
            notifier.notify(
                title: "Solidtime: \(status.label)", body: "Arbeitszeit heute: \(formatDuration(today.total))"
            )
        }
        lastStatus = status
        renderBadge()

        // Feierabend zuerst: hat Vorrang und unterdrückt die anderen in diesem Tick
        var pinged = maybeRemindFeierabend(total: today.total)
        pinged = maybeRemindRunning(today.running, allowed: !pinged) || pinged
        maybeRemindIdle(running: today.running != nil, allowed: !pinged)
    }

    /// Pill aus dem letzten Refresh-Stand: Tagessumme, dahinter ein laufender
    /// Timer ohne Projekt, die Favoriten und alle übrigen heute gebuchten Projekte
    /// (Zeiten vom Server, also auch von anderen Geräten).
    private func renderBadge() {
        guard let today else { return }
        let all = projects?.map(\.project) ?? []
        let favoriteProjects = favorites.compactMap { id in all.first(where: { $0.id == id }) }
        // übrige Projekte mit Zeit heute oder laufendem Timer, in Menü-Reihenfolge
        let booked = all.filter { p in
            !favorites.contains(p.id) && ((today.byProject[p.id] ?? 0) > 0 || today.running?.projectId == p.id)
        }
        let chipProjects = favoriteProjects + booked
        // laufender Timer, dessen Projekt keinen Chip hat (ohne Projekt/unbekannt)
        let extra = today.running.flatMap { r in chipProjects.contains(where: { $0.id == r.projectId }) ? nil : r }
        // Kurznamen: Projekte zuerst, damit ihre Kürzel nicht vom Extra-Chip abhängen
        var short = shortNames(
            chipProjects.map(\.name) + (extra.map { [projectName(for: $0)] } ?? []),
            fixed: chipProjects.map { settings.abbreviation(for: $0.id) }
        )

        settings.shownAbbreviations = Dictionary(
            zip(chipProjects.map(\.id), short.prefix(chipProjects.count)), uniquingKeysWith: { a, _ in a }
        )

        var chips: [Badge.Chip] = []
        if let extra {
            chips.append(Badge.Chip(
                projectId: extra.projectId,
                name: short.removeLast(),
                fullName: projectName(for: extra),
                color: projectColor(for: extra.projectId),
                symbol: projectSymbol(for: extra.projectId),
                time: chipTime(today.currentTask),
                active: true
            ))
        }
        for (p, name) in zip(chipProjects, short) {
            chips.append(Badge.Chip(
                projectId: p.id,
                name: name,
                fullName: p.name,
                color: NSColor(hex: p.color),
                symbol: settings.symbol(for: p),
                time: chipTime(today.byProject[p.id] ?? 0),
                active: today.running?.projectId == p.id
            ))
        }
        setBadge(formatDuration(today.total), color: WorkStatus(totalSeconds: today.total).color, chips: chips)
    }

    /// Zeit für einen Chip; unter einer Minute (würde „0:00“ zeigen) keine Zeit.
    private func chipTime(_ seconds: Int) -> String? {
        seconds >= 60 ? formatDuration(seconds) : nil
    }

    private func setBadge(_ total: String, color: NSColor, chips: [Badge.Chip] = []) {
        badgeContent = (total, color, chips)
        layoutBadge()
    }

    /// Zeichnet die Pill in der dichtesten Stufe, die neben die Kamera-Notch passt.
    /// Sonst blendet macOS das ganze Status-Item aus.
    private func layoutBadge(recheck: Bool = true) {
        guard let (total, color, chips) = badgeContent, let button = statusItem.button else { return }
        let budget = availableWidth()
        var rendered = Badge.image(total: total, color: color, chips: chips)
        for density in Badge.Density.allCases.dropFirst() {
            // Button ist um den Bildrand breiter als das Bild selbst
            let buttonWidth = rendered.image.size.width + Self.buttonPadding
            guard let budget, buttonWidth > budget else { break }
            rendered = Badge.image(total: total, color: color, chips: chips, density: density)
        }
        let (image, hits) = rendered
        button.image = image
        badgeHits = hits
        // Tooltips mit vollem Namen je Chip; erst nach dem Layout, weil die
        // Button-Breite (und damit der Bild-Versatz) sich mit dem Bild ändert
        DispatchQueue.main.async { [weak self] in
            guard let self, let button = statusItem.button else { return }
            // Beim ersten Anzeigen steht die Position erst nach dem Layout fest:
            // einmal mit dem echten Platz neu einpassen
            if recheck, availableWidth() != budget { return layoutBadge(recheck: false) }
            button.removeAllToolTips()
            toolTipOwners = hits.map { $0.chip.fullName as NSString }
            let offset = (button.bounds.width - image.size.width) / 2
            for (hit, owner) in zip(hits, toolTipOwners) {
                let rect = NSRect(
                    x: offset + hit.range.lowerBound, y: 0,
                    width: hit.range.upperBound - hit.range.lowerBound, height: button.bounds.height
                )
                // ohne NSViewToolTipOwner-Protokoll nutzt AppKit die description des Owners
                button.addToolTip(rect, owner: owner, userData: nil)
            }
        }
    }

    /// Breite zwischen rechtem Notch-Rand und rechter Kante des Status-Items.
    /// Die rechte Kante liegt fest (Items rechts davon), die Pill wächst nach
    /// links. nil: Bildschirm ohne Notch oder Position noch unbekannt.
    private func availableWidth() -> CGFloat? {
        guard let window = statusItem.button?.window, let screen = window.screen ?? NSScreen.main,
              let rightArea = screen.auxiliaryTopRightArea, window.frame.width > 0
        else { return nil }
        // auxiliaryTopRightArea ist relativ zum Bildschirm, window.frame global
        let notchRight = screen.frame.minX + rightArea.minX
        return window.frame.maxX - notchRight - Self.notchMargin
    }

    private func projectColor(for projectId: String?) -> NSColor? {
        NSColor(hex: projects?.first(where: { $0.project.id == projectId })?.project.color)
    }

    private func projectName(for entry: TimeEntry) -> String {
        if let pid = entry.projectId, let p = projects?.first(where: { $0.project.id == pid }) {
            return p.project.name
        }
        return entry.description ?? ""
    }

    // MARK: - Erinnerungen

    /// Alle `reminderSeconds` Laufzeit desselben Timers einmal nachfragen.
    private func maybeRemindRunning(_ entry: TimeEntry?, allowed: Bool) -> Bool {
        guard let entry, let start = entry.startDate else {
            reminderEntryId = nil
            return false
        }
        let elapsed = Int(Date().timeIntervalSince(start))
        let bucket = elapsed / Self.reminderSeconds
        if entry.id != reminderEntryId {
            // neuer Timer: aktuellen Stand übernehmen, ohne für bereits
            // verstrichene Intervalle nachträglich zu erinnern
            reminderEntryId = entry.id
            reminderBucket = bucket
            return false
        }
        guard allowed, bucket > reminderBucket, bucket >= 1 else { return false }
        reminderBucket = bucket
        notifier.notify(
            title: "Solidtime",
            subtitle: "Zum Wechseln hier klicken",
            body: "„\(projectName(for: entry))“ läuft seit \(elapsed / 60) Min – noch aktuell?",
            ping: true
        )
        return true
    }

    /// Erinnert beim Start und danach alle `reminderSeconds` ans Tracken, solange
    /// kein Timer läuft. Läuft ein Timer, erinnert der nächste Leerlauf sofort.
    private func maybeRemindIdle(running: Bool, allowed: Bool) {
        if running {
            idleReminderNext = nil
            return
        }
        let now = Date()
        if let next = idleReminderNext, now < next { return }
        idleReminderNext = now.addingTimeInterval(TimeInterval(Self.reminderSeconds))
        guard allowed else { return }
        notifier.notify(
            title: "Solidtime", subtitle: "Zum Starten hier klicken", body: "Kein Timer läuft – jetzt tracken?",
            ping: true
        )
    }

    /// Erinnert einmalig, sobald die heutige Zeit eine Feierabend-Schwelle
    /// überschreitet. Fällt die Zeit wieder darunter (Tageswechsel), wird die
    /// Schwelle freigegeben.
    private func maybeRemindFeierabend(total: Int) -> Bool {
        feierabendFired = feierabendFired.filter { $0 <= total }
        let crossed = Self.feierabendThresholds.filter { total >= $0 && !feierabendFired.contains($0) }
        guard !crossed.isEmpty else { return false }
        // alle als gemeldet markieren, aber nur einmal pingen (z. B. nach Aufwachen)
        feierabendFired.formUnion(crossed)
        notifier.notify(
            title: "Solidtime",
            subtitle: "Zum Stoppen hier klicken",
            body: "Schon \(formatDuration(total)) heute – Zeit für Feierabend?",
            ping: true
        )
        return true
    }

    // MARK: - Menü

    /// Baut das Menü beim Öffnen frisch aus dem letzten Refresh-Stand auf.
    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu()
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        menu.minimumWidth = MenuHeader.width

        let status = today.map { WorkStatus(totalSeconds: $0.total) }
        menu.addItem(MenuHeader(
            today: today.map { formatDuration($0.total) } ?? "–:––",
            todayColor: Color(nsColor: status?.color ?? .secondaryLabelColor),
            week: weekTotal.map(formatDuration) ?? "–:––",
            running: today?.running.map {
                (
                    projectName(for: $0), $0.description, Color(nsColor: projectColor(for: $0.projectId) ?? .white),
                    projectSymbol(for: $0.projectId) ?? ProjectIcon.fallback
                )
            },
            distribution: distribution(),
            error: errorMessage
        ).menuItem())
        menu.addItem(.separator())

        addProjectItems(to: menu)
        menu.addItem(.separator())

        menu.addItem(action("Solidtime öffnen", #selector(openWeb), symbol: "safari"))
        menu.addItem(action("Aktualisieren", #selector(manualRefresh), key: "r", symbol: "arrow.clockwise"))
        menu.addItem(.separator())
        menu.addItem(action("Einstellungen …", #selector(openSettings), key: ",", symbol: "gearshape"))
        menu.addItem(.separator())
        menu.addItem(disabled(versionText))
        menu.addItem(action(
            "Beenden", #selector(NSApplication.terminate(_:)), key: "q", symbol: "power", target: NSApp
        ))
    }

    /// Projekte gruppiert nach Kunde (Abschnittsüberschrift), mit Punkt in
    /// Projektfarbe, Häkchen beim laufenden und heute getrackter Zeit rechtsbündig.
    private func addProjectItems(to menu: NSMenu) {
        if let projectsError {
            menu.addItem(disabled(projectsError))
            return
        }
        guard let projects else { return }
        if projects.isEmpty {
            menu.addItem(disabled("Keine aktiven Projekte"))
            return
        }

        // Tab-Stopp rechts neben dem längsten Projektnamen, damit Zeiten eine Spalte bilden
        let font = NSFont.menuFont(ofSize: 0)
        let longest = projects.map { ($0.project.name as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let style = NSMutableParagraphStyle()
        style.tabStops = [NSTextTab(textAlignment: .right, location: ceil(longest) + 56)]
        let timeAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]

        let activeId = today?.running?.projectId
        var currentClient: String?
        for p in projects where !settings.hidden.contains(p.project.id) || p.project.id == activeId {
            let client = p.clientName.isEmpty ? Self.noClientLabel : p.clientName
            if client != currentClient {
                currentClient = client
                menu.addItem(.sectionHeader(title: client))
            }
            let item = action(p.project.name, #selector(projectClicked(_:)))
            let title = NSMutableAttributedString(
                string: p.project.name, attributes: [.font: font, .paragraphStyle: style]
            )
            let secs = today?.byProject[p.project.id] ?? 0
            if secs >= 60 {
                title.append(NSAttributedString(string: "\t" + formatDuration(secs), attributes: timeAttrs))
                title.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: title.length))
            }
            item.attributedTitle = title
            item.image = ProjectIcon.image(
                settings.symbol(for: p.project), color: NSColor(hex: p.project.color) ?? .tertiaryLabelColor, size: 10
            )
            item.state = p.project.id == activeId ? .on : .off
            item.representedObject = p.project.id
            menu.addItem(item)
        }
    }

    /// Heutige Zeit je Projekt absteigend; Zeit ohne Projekt als eigenes Segment.
    private func distribution() -> [DistributionBar.Segment] {
        guard let today else { return [] }
        var segments = today.byProject.map { id, secs in
            let project = projects?.first(where: { $0.project.id == id })?.project
            return DistributionBar.Segment(
                id: id,
                name: project?.name ?? "Unbekanntes Projekt",
                color: Color(nsColor: NSColor(hex: project?.color) ?? .systemGray),
                seconds: secs
            )
        }
        let withoutProject = today.total - today.byProject.values.reduce(0, +)
        if withoutProject > 0 {
            segments.append(.init(id: "", name: "Ohne Projekt", color: Color(nsColor: .systemGray), seconds: withoutProject))
        }
        return segments.filter { $0.seconds > 0 }.sorted { $0.seconds > $1.seconds }
    }

    private func projectSymbol(for projectId: String?) -> String? {
        projects?.first(where: { $0.project.id == projectId }).flatMap { settings.symbol(for: $0.project) }
    }

    /// „Version 2.0.0 (Build 26 · abc1234)“ aus der Info.plist; ohne Bundle „Entwicklungs-Build“.
    private var versionText: String {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let version = info["CFBundleShortVersionString"] as? String else { return "Entwicklungs-Build" }
        var details = [(info["CFBundleVersion"] as? String).map { "Build \($0)" }]
        details.append(info["SolidtimeBarCommit"] as? String)
        let extra = details.compactMap { $0 }.joined(separator: " · ")
        return extra.isEmpty ? "Version \(version)" : "Version \(version) (\(extra))"
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func action(
        _ title: String, _ selector: Selector, key: String = "", symbol: String? = nil, target: AnyObject? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = target ?? self
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        return item
    }

    // MARK: - Aktionen

    /// Klick auf die Pill: auf einem Chip Timer wechseln/stoppen, sonst Menü öffnen.
    @objc private func statusItemClicked() {
        guard let button = statusItem.button, let event = NSApp.currentEvent,
              event.type == .leftMouseUp, !event.modifierFlags.contains(.control),
              let window = button.window, let imageWidth = button.image?.size.width
        else { return openMenu() }
        // Bild ist im Button zentriert -> Klickposition in Bild-Koordinaten umrechnen.
        // Mausposition statt event.locationInWindow: das Status-Item liefert dort
        // immer die Button-Mitte, nicht die echte Klickstelle.
        let inWindow = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let x = button.convert(inWindow, from: nil).x - (button.bounds.width - imageWidth) / 2
        guard let chip = badgeHits.first(where: { $0.range.contains(x) })?.chip else { return openMenu() }
        if let id = chip.projectId {
            switchTimer(to: id)
        } else {
            // laufender Timer ohne Projekt: nur stoppen
            Task {
                do {
                    try await api.stopRunning()
                } catch {
                    notifier.notify(title: "Solidtime", body: "Aktion fehlgeschlagen: \(error.localizedDescription)")
                }
                await refresh()
            }
        }
    }

    /// Öffnet das Menü unter dem Status-Item (statusItem.menu nur kurz setzen).
    private func openMenu() {
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func projectClicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        switchTimer(to: id)
    }

    /// Startet den Timer im Projekt; läuft er dort schon, wird er gestoppt.
    private func switchTimer(to projectId: String) {
        guard let project = projects?.first(where: { $0.project.id == projectId })?.project else { return }
        Task {
            do {
                try await api.switchTo(project)
            } catch {
                notifier.notify(title: "Solidtime", body: "Aktion fehlgeschlagen: \(error.localizedDescription)")
            }
            // der Refresh zeigt danach den echten Zustand an
            await refresh()
        }
    }

    @objc private func manualRefresh() {
        // Projektliste ebenfalls neu vom Server holen
        triggerRefresh(reloadProjects: true)
    }

    @objc private func openWeb() {
        if let url = URL(string: config.url), !config.url.isEmpty {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openSettings() {
        settingsWindow.show()
    }
}
