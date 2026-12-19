import AppKit
import SwiftUI

/// Menubar-Item, Popover-Panels, periodischer Refresh und Erinnerungen.
@MainActor
final class AppController: NSObject, NSPopoverDelegate {
    private static let refreshSeconds = 60

    /// Zugangsdaten aus den Einstellungen; ändern sich mit `applyConnection`
    private var connection = Connection.load()
    private var api: SolidtimeAPI
    /// letzter Serverstand plus offline ausgeführte Aktionen (auch auf der Platte)
    private var cache: OfflineCache
    /// seit wann Solidtime nicht erreichbar ist; nil = online
    private var offlineSince: Date?
    /// Fehler beim Nachsenden nur einmal melden, nicht bei jedem Refresh
    private var pendingErrorNotified = false
    /// Projekte beim nächsten Refresh neu laden, ohne die bisherigen vorher zu verwerfen
    private var reloadProjects = false
    private let notifier = Notifier()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    /// Hauptpanel oder Firmen-Dropdown unter der Pill
    private let popover = NSPopover()
    private enum PanelKind: Equatable {
        case main
        case client(String)
    }
    private var panelKind: PanelKind?
    /// zuletzt geschlossenes Panel: Klick auf denselben Bereich schließt nur
    private var lastClosed: (kind: PanelKind, at: Date)?
    /// Klickbereiche der Chips in der aktuell angezeigten Pill
    private var badgeHits: [Badge.Hit] = []
    /// zuletzt gezeigter Pill-Inhalt, für Neuberechnung bei Bildschirmwechsel
    private var badgeContent: (total: String, color: NSColor, chips: [Badge.Chip])?
    /// Abstand zur Notch und Rand des Buttons um das Bild (gemessen: 372 vs. 356)
    private static let notchMargin: CGFloat = 4
    private static let buttonPadding: CGFloat = 16
    /// Owner der Chip-Tooltips; addToolTip hält sie nicht selbst fest
    private var toolTipOwners: [NSString] = []

    /// Firmen, Kürzel, angeheftete und ausgeblendete Projekte (Fenster „Einstellungen“)
    private let settings = SettingsStore()
    private let updates = UpdateChecker()
    private let meetings = MeetingWatcher()
    private lazy var settingsWindow = SettingsWindow(
        store: settings, updates: updates,
        connection: ConnectionModel(
            saved: connection,
            pendingCount: { [weak self] in self?.pendingCount ?? 0 },
            apply: { [weak self] in self?.applyConnection($0) }
        ),
        meetings: meetings,
        history: history
    )

    // Zustand des letzten Refresh (Panels werden daraus aufgebaut)
    private var today: TodaySummary?
    /// Zeitpunkt des letzten `today`-Abrufs (Basis fürs Weiterzählen im Panel)
    private var todayMeasuredAt = Date()
    /// Tag/Woche im Kopfbereich des Hauptpanels
    private let history = HistoryModel()
    private var errorMessage: String?
    /// aktive Projekte (Pill, Panels, Einstellungen)
    private var projects: [ProjectWithClient]?
    /// archivierte Projekte: nur für Namen und Farben in Tages-/Wochenbalken
    private var archivedProjects: [ProjectWithClient] = []
    private var projectsError: String?
    private var lastStatus: WorkStatus?
    private var isRefreshing = false

    // Erinnerungs-Zustand
    private var reminderEntryId: String?
    /// nächste Nachfrage zum laufenden Timer
    private var reminderNext: Date?
    /// Intervall, mit dem `reminderNext` berechnet wurde (Änderung in den Einstellungen)
    private var reminderInterval = 0
    /// Zeitpunkt der nächsten Leerlauf-Erinnerung; nil -> beim nächsten Leerlauf sofort.
    private var idleReminderNext: Date?
    /// bereits gemeldete Warn-Schwellen (fallen beim Tageswechsel wieder raus)
    private var feierabendFired = Set<Int>()

    override init() {
        api = SolidtimeAPI(connection: connection)
        cache = OfflineCache.load(key: connection.cacheKey)
        super.init()

        // letzter Stand sofort zeigen, auch ohne Verbindung
        if !cache.projects.isEmpty { setProjects(cache.projects) }
        if cache.fetchedAt != nil { showEntries(notify: false) }

        history.load = { @MainActor [weak self] start in
            guard let self else { throw CancellationError() }
            return try await api.fetchWeek(containing: start)
        }
        history.segments = { [weak self] byProject in self?.segments(byProject) ?? [] }
        popover.behavior = .transient
        // Ohne Animation: Öffnen mit neuem Inhalt während der Schließ-Animation
        // (Mausdruck schließt, Loslassen öffnet) ließe das Popover unsichtbar
        popover.animates = false
        popover.delegate = self
        // Klick auf einen Firmen-Chip öffnet dessen Dropdown, alle anderen
        // Klicks das Hauptpanel (siehe statusItemClicked)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        notifier.onClick = { [weak self] in self?.showPanel(.main) }
        notifier.onStop = { [weak self] in self?.stopTimer() }
        updates.onUpdate = { [weak self] version, url in self?.notifyUpdate(version: version, url: url) }
        settings.preview = { [weak self] kind in self?.preview(kind) }
        updates.automatic = settings.autoUpdateCheck
        updates.start()
        applyWorkTime()
        settings.saveProjectColor = { [weak self] project, color in
            guard let self else { return }
            try await api.updateProjectColor(project, color: color)
            // neue Farbe vom Server holen: Pill, Panels und Einstellungen zeigen sie dann
            try await loadProjects()
            renderBadge()
            updatePanel()
        }
        settings.onChange = { [weak self] in
            guard let self else { return }
            updates.automatic = settings.autoUpdateCheck
            applyWorkTime()
            renderBadge()
            updatePanel()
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
        // Meetings öfter prüfen als der Refresh, damit die Nachfrage pünktlich kommt
        Task { [weak self] in
            while let self {
                self.checkMeetings()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    /// Fragt zu Beginn, vor und nach dem Ende von Kalender-Terminen nach, ob der Timer wechseln soll.
    private func checkMeetings() {
        let now = Date()
        let moments: [(MeetingWatcher.Moment, Bool, Int)] = [
            (.start, settings.meetingReminders, settings.meetingLeadMinutes),
            (.beforeEnd, settings.meetingBeforeEndReminders, settings.meetingBeforeEndMinutes),
            (.afterEnd, settings.meetingAfterEndReminders, settings.meetingAfterEndMinutes),
        ]
        for (moment, enabled, minutes) in moments where enabled {
            let due = meetings.due(
                now: now, moment: moment, offset: TimeInterval(minutes * 60),
                excluded: settings.meetingExcludedCalendars
            )
            // mehrere gleichzeitig: eine Notification fürs erste
            guard let meeting = due.first else { continue }
            notifyMeeting(meeting, moment: moment, now: now)
        }
    }

    private func notifyMeeting(_ meeting: MeetingWatcher.Meeting, moment: MeetingWatcher.Moment, now: Date) {
        let start = meeting.start.formatted(date: .omitted, time: .shortened)
        let end = meeting.end.formatted(date: .omitted, time: .shortened)
        let running = today?.running.map { "„\(projectName(for: $0))“" }
        let (subtitle, body): (String, String) = switch moment {
        case .start: (
            meeting.start > now ? "Beginnt um \(start)" : "Hat um \(start) begonnen",
            running.map { "\($0) läuft – Task wechseln?" } ?? "Kein Timer läuft – Task starten?"
        )
        case .beforeEnd: (
            meeting.end > now ? "Endet um \(end)" : "Hat um \(end) geendet",
            running.map { "\($0) läuft – gleich Task wechseln?" } ?? "Kein Timer läuft – Meeting noch erfassen?"
        )
        case .afterEnd: (
            "Hat um \(end) geendet",
            running.map { "\($0) läuft noch – Task wechseln?" } ?? "Kein Timer läuft – nächsten Task starten?"
        )
        }
        notifier.notify(
            title: "Meeting: \(meeting.title)", subtitle: subtitle, body: body,
            ping: true, category: running == nil ? nil : Notifier.stopCategory
        )
    }

    private func triggerRefresh(reloadProjects: Bool = false) {
        if reloadProjects { self.reloadProjects = true }
        Task { await refresh() }
    }

    // MARK: - Refresh

    private func setProjects(_ all: [ProjectWithClient]) {
        projects = all.filter { !$0.project.archived }
        archivedProjects = all.filter(\.project.archived)
        settings.projects = projects ?? []
    }

    /// Projekte (aktive und archivierte) vom Server holen und zwischenspeichern.
    private func loadProjects() async throws {
        let all = try await api.fetchProjects()
        setProjects(all)
        cache.projects = all
        cache.save()
    }

    private func refresh() async {
        guard connection.isComplete else {
            setBadge("setup", color: WorkStatus.red.color)
            errorMessage = "Solidtime-Instanz in den Einstellungen eintragen"
            updatePanel()
            return
        }
        guard !isRefreshing else { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            updatePanel()
        }

        // offline Gemerktes zuerst nachsenden, damit der Abruf danach den echten Stand zeigt
        await sendPending()

        if projects == nil || reloadProjects {
            do {
                try await loadProjects()
                reloadProjects = false
                projectsError = nil
            } catch where isOfflineError(error) {
                markOffline()
            } catch {
                projectsError = "Projekte: Fehler (\(error.localizedDescription))"
            }
        }

        do {
            let entries = try await api.fetchWeekEntries(containing: Date())
            // nicht übertragene lokale Einträge sichtbar lassen, bis sie nachgesendet sind
            let local = cache.pending.isEmpty ? [] : cache.entries.filter { $0.id.hasPrefix("local-") }
            cache.entries = entries + local
            cache.fetchedAt = Date()
            cache.save()
            offlineSince = nil
            errorMessage = nil
        } catch where isOfflineError(error) {
            markOffline()
        } catch {
            errorMessage = "Fehler: \(error.localizedDescription)"
            setBadge("!", color: WorkStatus.red.color)
            return
        }
        showEntries(notify: true)
    }

    private func markOffline() {
        if offlineSince == nil { offlineSince = Date() }
    }

    /// Heute und die laufende Woche aus dem Zwischenspeicher auswerten und anzeigen.
    /// `notify: false` beim Start: nur anzeigen, keine Erinnerungen.
    private func showEntries(notify: Bool) {
        let now = Date()
        let week = cache.weekEntries(now: now)
        let today = summarizeToday(week, now: now)
        self.today = today
        todayMeasuredAt = now
        history.store(week: isoWeekStart(now), days: groupByDay(week, now: now))
        if notify { apply(today) } else { renderBadge() }
    }

    /// Offline ausgeführte Starts/Stopps der Reihe nach an Solidtime schicken.
    private func sendPending() async {
        while let action = cache.pending.first {
            do {
                switch action {
                case .start(let projectId, let at):
                    // unbekanntes (inzwischen gelöschtes) Projekt: Aktion verwerfen
                    if let project = ((projects ?? []) + archivedProjects).first(where: { $0.project.id == projectId }) {
                        try await api.startEntry(project.project, at: at)
                    }
                case .stop(let at):
                    // läuft keiner mehr, wurde anderswo gestoppt: nichts zu tun
                    try await api.stopRunning(at: at)
                }
                cache.pending.removeFirst()
                cache.save()
                pendingErrorNotified = false
            } catch {
                if isOfflineError(error) {
                    markOffline()
                } else if !pendingErrorNotified {
                    pendingErrorNotified = true
                    notifier.notify(
                        title: "Solidtime", body: "Offline gemerkte Aktion lässt sich nicht übertragen: \(error.localizedDescription)"
                    )
                }
                return
            }
        }
    }

    /// Wartende Aktionen samt lokaler Einträge verwerfen (Rückfrage vorher).
    private func discardPending() {
        let alert = NSAlert()
        alert.messageText = "Offline gemerkte Aktionen verwerfen?"
        alert.informativeText = "\(cache.pending.count) Start/Stopp-Aktionen gehen nicht mehr an Solidtime. Die lokal erfassten Zeiten gehen verloren."
        alert.addButton(withTitle: "Verwerfen")
        alert.addButton(withTitle: "Abbrechen")
        alert.alertStyle = .warning
        closePanel()
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        cache.pending = []
        cache.entries.removeAll { $0.id.hasPrefix("local-") }
        cache.save()
        triggerRefresh()
    }

    /// Neue Zugangsdaten übernehmen; bei anderer Instanz/Organisation Zwischenspeicher leeren.
    func applyConnection(_ new: Connection) {
        new.save(replacing: connection)
        let changed = new.cacheKey != connection.cacheKey
        connection = new
        api = SolidtimeAPI(connection: new)
        if changed {
            cache = OfflineCache(key: new.cacheKey)
            cache.save()
            projects = nil
            archivedProjects = []
            settings.projects = []
            today = nil
            history.removeAll()
        }
        offlineSince = nil
        errorMessage = nil
        triggerRefresh(reloadProjects: true)
    }

    /// Hinweis im Hauptpanel; nil = online und nichts offen
    private var offlineText: String? {
        let count = cache.pending.count
        let waiting = count == 0 ? nil : count == 1 ? "1 Aktion wartet" : "\(count) Aktionen warten"
        guard let since = offlineSince else { return waiting.map { "\($0) auf Übertragung" } }
        let time = since.formatted(date: Calendar.current.isDateInToday(since) ? .omitted : .abbreviated, time: .shortened)
        return (["Offline seit \(time)"] + (waiting.map { [$0] } ?? [])).joined(separator: " · ")
    }

    /// Anzahl offline gemerkter Aktionen (Rückfrage beim Instanzwechsel)
    var pendingCount: Int { cache.pending.count }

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

        // Warnung zuerst: hat Vorrang und unterdrückt die anderen in diesem Tick
        var pinged = maybeWarn(total: today.total, running: today.running != nil)
        pinged = maybeRemindRunning(today.running, allowed: !pinged) || pinged
        maybeRemindIdle(running: today.running != nil, allowed: !pinged)
    }

    /// Pill aus dem letzten Refresh-Stand: Tagessumme, dahinter ein laufender
    /// Timer ohne Projekt, die Kunden aus den Einstellungen, alle übrigen heute
    /// gebuchten Kunden (Zeiten vom Server, also auch von anderen Geräten) und
    /// zuletzt die Super-Sticky-Projekte.
    private func renderBadge() {
        guard let today else { return }
        let clients = settings.clients
        let favorites = settings.favoriteClients.compactMap { id in clients.first(where: { $0.id == id }) }
        // übrige Firmen mit Zeit heute oder laufendem Timer, in Menü-Reihenfolge
        let booked = clients.filter { c in
            let summary = clientSummary(c.id)
            return !settings.favoriteClients.contains(c.id) && (summary.seconds > 0 || summary.running != nil)
        }
        let chipClients = favorites + booked
        // laufender Timer, dessen Projekt keiner Firma zugeordnet ist (ohne Projekt/unbekannt)
        let runningKnown = today.running.map { r in projects?.contains(where: { $0.project.id == r.projectId }) ?? false }
        let extra = runningKnown == false ? today.running : nil
        let stickies = settings.superSticky.compactMap { id in projects?.first(where: { $0.project.id == id })?.project }
        // Kurznamen: Kunden zuerst, damit ihre Kürzel nicht von den übrigen Chips abhängen
        var short = shortNames(
            chipClients.map(\.name) + stickies.map(\.name) + (extra.map { [projectName(for: $0)] } ?? []),
            fixed: chipClients.map { settings.abbreviation(forClient: $0.id) }
                + stickies.map { settings.abbreviation(forProject: $0.id) }
        )

        settings.shownAbbreviations = Dictionary(
            zip(chipClients.map(\.id) + stickies.map(\.id), short), uniquingKeysWith: { a, _ in a }
        )

        var chips: [Badge.Chip] = []
        if let extra {
            chips.append(Badge.Chip(
                clientId: nil,
                name: short.removeLast(),
                fullName: projectName(for: extra),
                color: projectColor(for: extra.projectId),
                symbol: projectSymbol(for: extra.projectId),
                time: chipTime(today.currentTask),
                active: true
            ))
        }
        for (c, name) in zip(chipClients, short) {
            let summary = clientSummary(c.id)
            chips.append(Badge.Chip(
                clientId: c.id,
                name: name,
                fullName: summary.running.map { "\(c.name) · \($0.name)" } ?? c.name,
                color: summary.color,
                symbol: settings.clientIcon(c.id),
                time: chipTime(summary.seconds),
                active: summary.running != nil
            ))
        }
        for (p, name) in zip(stickies, short.dropFirst(chipClients.count)) {
            chips.append(Badge.Chip(
                clientId: nil,
                projectId: p.id,
                name: name,
                fullName: p.name,
                color: settings.projectColor(p),
                symbol: settings.projectIcon(p),
                time: chipTime(today.byProject[p.id] ?? 0),
                active: today.running?.projectId == p.id
            ))
        }
        setBadge(formatDuration(today.total), color: WorkStatus(totalSeconds: today.total).color, chips: chips)
    }

    /// Projekte einer Firma ("" = ohne Kunde) in Menü-Reihenfolge.
    private func clientProjects(_ clientId: String) -> [Project] {
        projects?.map(\.project).filter { ($0.clientId ?? "") == clientId } ?? []
    }

    /// Heutige Summe, laufendes Projekt und Farbe eines Kunden. Farbe: eigene aus den
    /// Einstellungen, sonst die des laufenden Projekts, sonst des meistgebuchten, sonst des ersten.
    private func clientSummary(_ clientId: String) -> (seconds: Int, running: Project?, color: NSColor?) {
        let all = clientProjects(clientId)
        let byProject = today?.byProject ?? [:]
        let running = all.first { $0.id == today?.running?.projectId }
        let busiest = all.max { (byProject[$0.id] ?? 0) < (byProject[$1.id] ?? 0) }
        let leading = running ?? (busiest.map { (byProject[$0.id] ?? 0) > 0 } == true ? busiest : all.first)
        let color = settings.clientColor(clientId) ?? leading.flatMap(settings.projectColor)
        return (all.reduce(0) { $0 + (byProject[$1.id] ?? 0) }, running, color)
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
        let offline = offlineSince != nil || !cache.pending.isEmpty
        var rendered = Badge.image(total: total, color: color, chips: chips, offline: offline)
        for density in Badge.Density.allCases.dropFirst() {
            // Button ist um den Bildrand breiter als das Bild selbst
            let buttonWidth = rendered.image.size.width + Self.buttonPadding
            guard let budget, buttonWidth > budget else { break }
            rendered = Badge.image(total: total, color: color, chips: chips, density: density, offline: offline)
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
        projects?.first(where: { $0.project.id == projectId }).flatMap { settings.projectColor($0.project) }
    }

    private func projectName(for entry: TimeEntry) -> String {
        if let pid = entry.projectId, let p = projects?.first(where: { $0.project.id == pid }) {
            return p.project.name
        }
        return entry.description ?? ""
    }

    // MARK: - Erinnerungen

    /// Alle `runningReminderMinutes` Laufzeit desselben Timers einmal nachfragen
    /// (nur an den eingestellten Tagen im Zeitfenster).
    private func maybeRemindRunning(_ entry: TimeEntry?, allowed: Bool) -> Bool {
        let interval = settings.runningReminderMinutes * 60
        guard let entry, let start = entry.startDate, interval > 0 else {
            reminderEntryId = nil
            return false
        }
        let now = Date()
        let elapsed = Int(now.timeIntervalSince(start))
        // nächstes volles Intervall ab Timerstart, ohne für bereits verstrichene nachzufragen
        let upcoming = { start.addingTimeInterval(TimeInterval((elapsed / interval + 1) * interval)) }
        if entry.id != reminderEntryId || interval != reminderInterval {
            reminderEntryId = entry.id
            reminderInterval = interval
            reminderNext = upcoming()
            return false
        }
        guard let next = reminderNext, now >= next else { return false }
        reminderNext = upcoming()
        guard allowed, settings.remindersActive(at: now) else { return false }
        notifyRunning(project: projectName(for: entry), minutes: elapsed / 60)
        return true
    }

    /// Erinnert beim Start und danach alle `idleReminderMinutes` ans Tracken, solange
    /// kein Timer läuft. Läuft ein Timer oder beginnt das Zeitfenster, erinnert der
    /// nächste Leerlauf sofort.
    private func maybeRemindIdle(running: Bool, allowed: Bool) {
        let now = Date()
        let interval = settings.idleReminderMinutes * 60
        if running || interval == 0 || !settings.remindersActive(at: now) {
            idleReminderNext = nil
            return
        }
        if let next = idleReminderNext, now < next { return }
        idleReminderNext = now.addingTimeInterval(TimeInterval(interval))
        guard allowed else { return }
        notifyIdle()
    }

    /// Warnt einmalig, sobald die heutige Zeit eine Schwelle aus den Einstellungen
    /// erreicht und ein Timer läuft (unabhängig vom Zeitfenster der Nachfragen). Ohne laufenden Timer bleibt die Schwelle offen
    /// (Warnung beim nächsten Start). Fällt die Zeit wieder darunter
    /// (Tageswechsel), wird die Schwelle freigegeben.
    private func maybeWarn(total: Int, running: Bool) -> Bool {
        feierabendFired = feierabendFired.filter { $0 <= total }
        guard running else { return false }
        let crossed = Set(settings.warnings).filter { total >= $0 && !feierabendFired.contains($0) }
        guard let highest = crossed.max() else { return false }
        // alle als gemeldet markieren, aber nur einmal pingen (z. B. nach Aufwachen)
        feierabendFired.formUnion(crossed)
        notifyWarning(highest)
        return true
    }

    // MARK: - Notification-Texte (auch für die Vorschau in den Einstellungen)

    private func notifyRunning(project: String, minutes: Int) {
        notifier.notify(
            title: "Solidtime",
            subtitle: "Zum Wechseln hier klicken",
            body: "„\(project)“ läuft seit \(minutes) Min – noch aktuell?",
            ping: true
        )
    }

    private func notifyIdle() {
        notifier.notify(
            title: "Solidtime", subtitle: "Zum Starten hier klicken", body: "Kein Timer läuft – jetzt tracken?",
            ping: true
        )
    }

    private func notifyWarning(_ seconds: Int) {
        notifier.notify(
            title: "Solidtime",
            subtitle: "Zum Stoppen hier klicken",
            body: "Heute schon \(formatDuration(seconds)) Std erfasst, Timer läuft noch",
            ping: true
        )
    }

    private func notifyUpdate(version: String, url: URL?) {
        notifier.notify(
            title: "SolidtimeBar \(version) verfügbar", body: "Zum Öffnen der Release-Seite hier klicken", url: url
        )
    }

    /// Vorschau aus den Einstellungen: dieselben Texte wie im Betrieb, mit dem
    /// laufenden Projekt bzw. Beispieldaten; ohne Zeitfenster- und Schalter-Prüfung.
    private func preview(_ kind: NotificationPreview) {
        let now = Date()
        switch kind {
        case .running:
            let project = today?.running.map(projectName(for:)) ?? "Projekt"
            notifyRunning(project: project, minutes: max(settings.runningReminderMinutes, 15))
        case .idle:
            notifyIdle()
        case .warning(let seconds):
            notifyWarning(seconds)
        case .meeting(let moment):
            let hour: TimeInterval = 3600
            let (start, end): (Date, Date) = switch moment {
            case .start:
                (now.addingTimeInterval(TimeInterval(settings.meetingLeadMinutes * 60)), now.addingTimeInterval(TimeInterval(settings.meetingLeadMinutes * 60) + hour))
            case .beforeEnd:
                (now.addingTimeInterval(TimeInterval(settings.meetingBeforeEndMinutes * 60) - hour), now.addingTimeInterval(TimeInterval(settings.meetingBeforeEndMinutes * 60)))
            case .afterEnd:
                (now.addingTimeInterval(-TimeInterval(settings.meetingAfterEndMinutes * 60) - hour), now.addingTimeInterval(-TimeInterval(settings.meetingAfterEndMinutes * 60)))
            }
            notifyMeeting(MeetingWatcher.Meeting(key: "vorschau", title: "Beispiel-Meeting", start: start, end: end), moment: moment, now: now)
        case .update:
            notifyUpdate(version: AppVersion.short ?? "1.0.0", url: nil)
        }
    }

    // MARK: - Panels

    /// Panel-Inhalt aus dem letzten Refresh-Stand.
    private func panelView(_ kind: PanelKind) -> AnyView {
        switch kind {
        case .client(let id):
            let name = settings.clients.first(where: { $0.id == id })?.name ?? ""
            return AnyView(ClientPanel(client: panelClient(id, name: name)) { [weak self] id in
                self?.toggleFromPanel(id)
            })
        case .main:
            let header = MenuHeader(
                history: history,
                running: today?.running.map {
                    (
                        projectName(for: $0), $0.description, Color(nsColor: projectColor(for: $0.projectId) ?? .white),
                        projectSymbol(for: $0.projectId) ?? MDI.fallback
                    )
                },
                error: errorMessage
            )
            // auch Kunden mit nur archivierten Projekten: deren Zeiten zeigt die Historie
            let clients = allClients.map { panelClient($0.id, name: $0.name) }
            let message = projectsError ?? (projects == nil ? "Projekte werden geladen …"
                : !clients.contains(where: \.hasRows) ? "Keine aktiven Projekte" : nil)
            let actions = PanelActions(
                toggle: { [weak self] id in self?.toggleFromPanel(id) },
                discardPending: { [weak self] in self?.discardPending() },
                openWeb: { [weak self] in self?.closePanel(); self?.openWeb() },
                refresh: { [weak self] in self?.manualRefresh() },
                settings: { [weak self] in self?.closePanel(); self?.openSettings() }
            )
            return AnyView(MainPanel(
                header: header, clients: clients, message: message, offline: offlineText,
                hasPending: !cache.pending.isEmpty, version: AppVersion.text, actions: actions
            ))
        }
    }

    /// Firma mit ihren sichtbaren Projekten; angeheftete zuerst, ein ausgeblendetes
    /// Projekt mit laufendem Timer bleibt sichtbar.
    private func panelClient(_ id: String, name: String) -> PanelClient {
        let activeId = today?.running?.projectId
        let rows = clientProjects(id)
            .filter { !settings.hidden.contains($0.id) || $0.id == activeId }
            .map { p in
                PanelProject(
                    id: p.id,
                    name: p.name,
                    color: Color(nsColor: settings.projectColor(p) ?? .tertiaryLabelColor),
                    symbol: settings.projectIcon(p),
                    seconds: today?.byProject[p.id] ?? 0,
                    running: p.id == activeId,
                    measuredAt: todayMeasuredAt
                )
            }
        let summary = clientSummary(id)
        return PanelClient(
            id: id,
            name: name,
            color: Color(nsColor: summary.color ?? .tertiaryLabelColor),
            symbol: settings.clientIcon(id),
            seconds: summary.seconds,
            running: summary.running != nil,
            measuredAt: todayMeasuredAt,
            pinned: settings.pinned.compactMap { pid in rows.first(where: { $0.id == pid }) },
            others: rows.filter { !settings.pinned.contains($0.id) },
            projectIds: ((projects ?? []) + archivedProjects)
                .filter { ($0.project.clientId ?? "") == id }.map(\.project.id)
        )
    }

    /// Kunden aktiver Projekte (Menü-Reihenfolge), dahinter Kunden mit nur archivierten Projekten.
    private var allClients: [(id: String, name: String)] {
        var result = settings.clients
        var seen = Set(result.map(\.id))
        for p in archivedProjects where seen.insert(p.project.clientId ?? "").inserted {
            result.append((p.project.clientId ?? "", p.clientName.isEmpty ? "Ohne Kunde" : p.clientName))
        }
        return result
    }

    /// Öffnet ein Panel unter der Pill, bei einer Firma unter ihrem Chip.
    private func showPanel(_ kind: PanelKind, under rect: NSRect? = nil) {
        guard let button = statusItem.button else { return }
        let host = NSHostingController(rootView: panelView(kind))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        panelKind = kind
        if kind == .main { history.reset() }
        // offenes Einstellungsfenster mit nach vorne holen
        settingsWindow.bringToFront()
        // Menubar-App ohne Dock-Icon: aktivieren, damit Tastenkürzel greifen
        NSApp.activate()
        popover.show(relativeTo: rect ?? button.bounds, of: button, preferredEdge: .minY)
    }

    /// Aktualisiert ein offenes Panel nach Refresh oder Einstellungsänderung.
    private func updatePanel() {
        guard popover.isShown, let panelKind,
              let host = popover.contentViewController as? NSHostingController<AnyView>
        else { return }
        host.rootView = panelView(panelKind)
    }

    private func closePanel() {
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        if let panelKind { lastClosed = (panelKind, Date()) }
        panelKind = nil
    }

    private func toggleFromPanel(_ projectId: String) {
        closePanel()
        switchTimer(to: projectId)
    }

    /// Arbeitstage und Tagessoll aus den Einstellungen in die Diagramme übernehmen.
    private func applyWorkTime() {
        history.workDays = settings.effectiveWorkDays
        history.targets = settings.targetsByWeekday
    }

    /// Zeit je Projekt als Balkensegmente, absteigend; "" = ohne Projekt.
    /// Mit `chartByClient` je Kunde zusammengefasst, in der Kundenfarbe.
    private func segments(_ byProject: [String: Int]) -> [DistributionBar.Segment] {
        settings.chartByClient ? clientSegments(byProject) : projectSegments(byProject)
    }

    private func projectSegments(_ byProject: [String: Int]) -> [DistributionBar.Segment] {
        byProject.filter { $0.value > 0 }.map { id, secs in
            // Historie kann Zeiten in inzwischen archivierten Projekten enthalten
            let project = ((projects ?? []) + archivedProjects).first(where: { $0.project.id == id })?.project
            return DistributionBar.Segment(
                id: id,
                name: id.isEmpty ? "Ohne Projekt" : project?.name ?? "Unbekanntes Projekt",
                color: Color(nsColor: project.flatMap(settings.projectColor) ?? .systemGray),
                seconds: secs
            )
        }
        .sorted { $0.seconds > $1.seconds }
    }

    /// Kundenfarbe für die Balken: eigene, sonst die des ersten aktiven Projekts
    /// (wie die Vorschau in den Einstellungen), sonst `fallback`.
    private func chartClientColor(_ clientId: String, fallback: Project?) -> NSColor? {
        settings.clientColor(clientId)
            ?? clientProjects(clientId).first.flatMap(settings.projectColor)
            ?? fallback.flatMap(settings.projectColor)
    }

    private func clientSegments(_ byProject: [String: Int]) -> [DistributionBar.Segment] {
        let all = (projects ?? []) + archivedProjects
        var groups: [String: (name: String, color: NSColor?, seconds: Int)] = [:]
        for (id, secs) in byProject where secs > 0 {
            let entry = all.first { $0.project.id == id }
            // Zeit ohne Projekt bzw. in unbekanntem Projekt: eigener Abschnitt
            let key = entry.map { "client:" + ($0.project.clientId ?? "") } ?? "none"
            let name = entry.map { $0.clientName.isEmpty ? "Ohne Kunde" : $0.clientName }
                ?? (id.isEmpty ? "Ohne Projekt" : "Unbekanntes Projekt")
            let color = entry.flatMap { chartClientColor($0.project.clientId ?? "", fallback: $0.project) }
            groups[key, default: (name, color, 0)].seconds += secs
        }
        return groups.map { key, g in
            DistributionBar.Segment(id: key, name: g.name, color: Color(nsColor: g.color ?? .systemGray), seconds: g.seconds)
        }
        .sorted { $0.seconds > $1.seconds }
    }

    private func projectSymbol(for projectId: String?) -> String? {
        projects?.first(where: { $0.project.id == projectId }).map { settings.projectIcon($0.project) }
    }

    // MARK: - Aktionen

    /// Klick auf die Pill: auf einem Kunden-Chip dessen Dropdown, auf einem Projekt-Chip
    /// dessen Timer umschalten, auf dem Chip ohne Projekt Timer stoppen, sonst Hauptpanel.
    @objc private func statusItemClicked() {
        // ohne Zugangsdaten direkt zum Tab „Solidtime“
        guard connection.isComplete else { return settingsWindow.show(tab: 0) }
        guard let button = statusItem.button, let event = NSApp.currentEvent,
              event.type == .leftMouseUp, !event.modifierFlags.contains(.control),
              let window = button.window, let imageWidth = button.image?.size.width
        else { return open(.main) }
        // Bild ist im Button zentriert -> Klickposition in Bild-Koordinaten umrechnen.
        // Mausposition statt event.locationInWindow: das Status-Item liefert dort
        // immer die Button-Mitte, nicht die echte Klickstelle.
        let offset = (button.bounds.width - imageWidth) / 2
        let inWindow = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let x = button.convert(inWindow, from: nil).x - offset
        guard let hit = badgeHits.first(where: { $0.range.contains(x) }) else { return open(.main) }
        if let projectId = hit.chip.projectId {
            // Super-Sticky-Projekt: Timer direkt starten bzw. stoppen
            switchTimer(to: projectId)
        } else if let clientId = hit.chip.clientId {
            // Popover unter dem Chip statt unter der Pill-Mitte
            let rect = NSRect(
                x: offset + hit.range.lowerBound, y: button.bounds.minY,
                width: hit.range.upperBound - hit.range.lowerBound, height: button.bounds.height
            )
            open(.client(clientId), under: rect)
        } else {
            // laufender Timer ohne Projekt: nur stoppen
            stopTimer()
        }
    }

    /// Öffnet das Panel, außer derselbe Klick hat es gerade geschlossen: Das
    /// transiente Popover schließt schon beim Mausdruck, die Aktion kommt erst
    /// beim Loslassen.
    private func open(_ kind: PanelKind, under rect: NSRect? = nil) {
        if let lastClosed, lastClosed.kind == kind, Date().timeIntervalSince(lastClosed.at) < 0.3 { return }
        showPanel(kind, under: rect)
    }

    /// Startet den Timer im Projekt; läuft er dort schon, wird er gestoppt.
    /// Offline (oder solange noch Aktionen warten) lokal mit späterem Nachsenden.
    private func switchTimer(to projectId: String) {
        guard let project = projects?.first(where: { $0.project.id == projectId })?.project else { return }
        let offline = { [weak self] in
            guard let self else { return }
            cache.switchTo(projectId: project.id, name: project.name, at: Date())
            cache.save()
            showEntries(notify: false)
            updatePanel()
        }
        guard offlineSince == nil, cache.pending.isEmpty else { return offline() }
        Task {
            do {
                try await api.switchTo(project)
            } catch where isOfflineError(error) {
                markOffline()
                return offline()
            } catch {
                notifier.notify(title: "Solidtime", body: "Aktion fehlgeschlagen: \(error.localizedDescription)")
            }
            // der Refresh zeigt danach den echten Zustand an
            await refresh()
        }
    }

    /// Stoppt den laufenden Timer; offline lokal mit späterem Nachsenden.
    private func stopTimer() {
        let offline = { [weak self] in
            guard let self else { return }
            cache.stopRunning(at: Date())
            cache.save()
            showEntries(notify: false)
            updatePanel()
        }
        guard offlineSince == nil, cache.pending.isEmpty else { return offline() }
        Task {
            do {
                try await api.stopRunning()
            } catch where isOfflineError(error) {
                markOffline()
                return offline()
            } catch {
                notifier.notify(title: "Solidtime", body: "Aktion fehlgeschlagen: \(error.localizedDescription)")
            }
            await refresh()
        }
    }

    @objc private func manualRefresh() {
        // Projektliste und ältere Wochen ebenfalls neu vom Server holen
        history.clearCache()
        triggerRefresh(reloadProjects: true)
    }

    @objc private func openWeb() {
        if let url = URL(string: connection.url), !connection.url.isEmpty {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openSettings() {
        settingsWindow.show()
    }
}
