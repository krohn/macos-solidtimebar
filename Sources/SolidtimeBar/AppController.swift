import AppKit
import ServiceManagement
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

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        // Ein leeres Menü öffnet macOS per Linksklick nicht – daher sofort befüllen
        rebuildMenu()
        notifier.onClick = { [weak self] in self?.statusItem.button?.performClick(nil) }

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

        // bei laufendem Timer zusätzlich Projekt (in Projektfarbe) und dessen Zeit heute
        setBadge(
            formatDuration(today.total),
            color: status.color,
            running: today.running.map {
                Badge.Running(
                    project: projectName(for: $0),
                    projectColor: projectColor(for: $0.projectId),
                    projectTime: formatDuration(today.currentTask)
                )
            }
        )

        // Feierabend zuerst: hat Vorrang und unterdrückt die anderen in diesem Tick
        var pinged = maybeRemindFeierabend(total: today.total)
        pinged = maybeRemindRunning(today.running, allowed: !pinged) || pinged
        maybeRemindIdle(running: today.running != nil, allowed: !pinged)
    }

    private func setBadge(_ total: String, color: NSColor, running: Badge.Running? = nil) {
        statusItem.button?.image = Badge.image(total: total, color: color, running: running)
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
        guard let menu = statusItem.menu else { return }
        menu.removeAllItems()
        menu.minimumWidth = MenuHeader.width

        let status = today.map { WorkStatus(totalSeconds: $0.total) }
        menu.addItem(MenuHeader(
            today: today.map { formatDuration($0.total) } ?? "–:––",
            todayColor: Color(nsColor: status?.color ?? .secondaryLabelColor),
            week: weekTotal.map(formatDuration) ?? "–:––",
            running: today?.running.map {
                (projectName(for: $0), $0.description, Color(nsColor: projectColor(for: $0.projectId) ?? .white))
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
        let login = action("Beim Anmelden starten", #selector(toggleLaunchAtLogin), symbol: "person.badge.clock")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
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
        for p in projects {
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
            item.image = colorDot(NSColor(hex: p.project.color) ?? .tertiaryLabelColor)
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

    private func colorDot(_ color: NSColor) -> NSImage {
        let size: CGFloat = 10
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        image.isTemplate = false
        return image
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

    @objc private func projectClicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let project = projects?.first(where: { $0.project.id == id })?.project
        else { return }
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

    /// Autostart per Login-Item (SMAppService) an-/ausschalten.
    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            notifier.notify(title: "Solidtime", body: "Autostart fehlgeschlagen: \(error.localizedDescription)")
        }
        // Muss der Nutzer erst in den Systemeinstellungen zustimmen, dorthin führen
        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
        rebuildMenu()
    }
}
