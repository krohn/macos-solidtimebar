import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// Lokale Einstellungen (pro Gerät in `UserDefaults`): Kunden in der Pill samt
/// Reihenfolge und Kürzel, Farben, Icons und Sticky-Stufen, Arbeitszeit (pro Woche
/// oder je Wochentag), Nachfragen, Warnungen, Meeting-Nachfragen und Update-Check.
@MainActor
final class SettingsStore: ObservableObject {
    private static let favoriteClientsKey = "favoriteClientIds"
    private static let clientAbbreviationsKey = "clientAbbreviations"
    private static let pinnedKey = "favoriteProjectIds"
    private static let hiddenKey = "hiddenProjectIds"
    private static let clientIconsKey = "clientIcons"
    private static let clientColorsKey = "clientColors"
    private static let projectColorsKey = "projectColors"
    private static let projectIconsKey = "projectIcons"
    private static let superStickyKey = "superStickyProjectIds"
    private static let projectAbbreviationsKey = "projectAbbreviations"

    /// Wert in `projectColors`: Farbe des Kunden übernehmen
    static let clientColorToken = "kunde"

    /// Farbpalette von Solidtime (`ColorService::COLORS`), damit gewählte Farben
    /// auch in der Solidtime-Oberfläche als Standardfarbe erscheinen
    static let palette = [
        "#ef5350", "#ec407a", "#ab47bc", "#7e57c2", "#5c6bc0", "#42a5f5", "#29b6f6",
        "#26c6da", "#26a69a", "#66bb6a", "#9ccc65", "#d4e157", "#ffee58", "#ffca28",
        "#ffa726", "#ff7043", "#8d6e63", "#bdbdbd", "#78909c",
    ]
    private static let workDaysKey = "workDays"
    private static let weeklyHoursKey = "weeklyHours"
    private static let perWeekdayKey = "workTimePerWeekday"
    private static let weekdayHoursKey = "weekdayHours"
    private static let autoUpdateCheckKey = "autoUpdateCheck"
    private static let chartByClientKey = "chartColorByClient"
    private static let runningReminderKey = "runningReminderMinutes"
    private static let idleReminderKey = "idleReminderMinutes"
    private static let reminderDaysKey = "reminderDays"
    private static let warningsKey = "warningSeconds"
    private static let meetingRemindersKey = "meetingReminders"
    private static let meetingLeadKey = "meetingLeadMinutes"
    private static let meetingExcludedKey = "meetingExcludedCalendars"
    private static let meetingBeforeEndKey = "meetingBeforeEndReminders"
    private static let meetingBeforeEndMinutesKey = "meetingBeforeEndMinutes"
    private static let meetingAfterEndKey = "meetingAfterEndReminders"
    private static let meetingAfterEndMinutesKey = "meetingAfterEndMinutes"

    /// Firmen-IDs ("" = ohne Kunde) in Pill-Reihenfolge
    @Published var favoriteClients: [String] = [] {
        didSet { UserDefaults.standard.set(favoriteClients, forKey: Self.favoriteClientsKey); onChange?() }
    }
    /// eigene Kürzel je Firmen-ID (beliebig lang); fehlt eins, wird es berechnet
    @Published var clientAbbreviations: [String: String] = [:] {
        didSet { UserDefaults.standard.set(clientAbbreviations, forKey: Self.clientAbbreviationsKey); onChange?() }
    }
    /// Sticky: Projekte, die im Kunden-Dropdown oben stehen (in dieser Reihenfolge)
    @Published var pinned: [String] = [] {
        didSet { UserDefaults.standard.set(pinned, forKey: Self.pinnedKey); onChange?() }
    }
    /// Projekte, die im Dropdown nicht erscheinen
    @Published var hidden: Set<String> = [] {
        didSet { UserDefaults.standard.set(Array(hidden), forKey: Self.hiddenKey); onChange?() }
    }
    /// Super-Sticky: zusätzlich als eigener Chip in der Pill (in dieser Reihenfolge)
    @Published var superSticky: [String] = [] {
        didSet { UserDefaults.standard.set(superSticky, forKey: Self.superStickyKey); onChange?() }
    }
    /// MDI-Icon je Kunden-ID ("" = ohne Kunde); Standard für alle Projekte des Kunden
    @Published var clientIcons: [String: String] = [:] {
        didSet { UserDefaults.standard.set(clientIcons, forKey: Self.clientIconsKey); onChange?() }
    }
    /// eigene Farbe (`#rrggbb`) je Kunden-ID; fehlt sie, gilt die Farbe seiner Projekte
    @Published var clientColors: [String: String] = [:] {
        didSet { UserDefaults.standard.set(clientColors, forKey: Self.clientColorsKey); onChange?() }
    }
    /// nur `clientColorToken` je Projekt-ID: Kundenfarbe statt Solidtime-Farbe.
    /// Eigene Projektfarben speichert Solidtime selbst (`saveProjectColor`).
    @Published var projectColors: [String: String] = [:] {
        didSet { UserDefaults.standard.set(projectColors, forKey: Self.projectColorsKey); onChange?() }
    }
    /// eigener Pill-Text je Projekt-ID (Super-Sticky-Chip); fehlt er, wird er berechnet
    @Published var projectAbbreviations: [String: String] = [:] {
        didSet { UserDefaults.standard.set(projectAbbreviations, forKey: Self.projectAbbreviationsKey); onChange?() }
    }
    /// eigenes MDI-Icon je Projekt-ID; fehlt es, gilt das Icon des Kunden
    @Published var projectIcons: [String: String] = [:] {
        didSet { UserDefaults.standard.set(projectIcons, forKey: Self.projectIconsKey); onChange?() }
    }
    /// Arbeitstage pro Woche (1–7): Teiler für den Schnitt und das Tagessoll
    @Published var workDays: Int = 0 {
        didSet {
            // nur bei Abweichung neu setzen, sonst Endlosrekursion beim Schreiben per Key-Path
            if !(1...7).contains(workDays) { workDays = min(max(workDays, 1), 7) }
            UserDefaults.standard.set(workDays, forKey: Self.workDaysKey)
            onChange?()
        }
    }
    /// Wochenarbeitszeit in Stunden; 0 = keine Soll-Linie
    @Published var weeklyHours: Double = 0 {
        didSet {
            // nur bei Abweichung neu setzen, sonst Endlosrekursion beim Schreiben per Key-Path
            if !(0...80).contains(weeklyHours) { weeklyHours = min(max(weeklyHours, 0), 80) }
            UserDefaults.standard.set(weeklyHours, forKey: Self.weeklyHoursKey)
            onChange?()
        }
    }
    /// Sollarbeitszeit je Wochentag statt Wochenarbeitszeit ÷ Arbeitstage
    @Published var workTimePerWeekday: Bool = false {
        didSet { UserDefaults.standard.set(workTimePerWeekday, forKey: Self.perWeekdayKey); onChange?() }
    }
    /// Sollstunden je Wochentag (`Calendar`-Wochentag, 1 = Sonntag); fehlend oder 0 = frei
    @Published var weekdayHours: [Int: Double] = [:] {
        didSet {
            let plist = Dictionary(uniqueKeysWithValues: weekdayHours.map { (String($0.key), $0.value) })
            UserDefaults.standard.set(plist, forKey: Self.weekdayHoursKey)
            onChange?()
        }
    }
    /// Tages-/Wochenbalken nach Kunden statt nach Projekten zusammenfassen und färben
    @Published var chartByClient: Bool = false {
        didSet { UserDefaults.standard.set(chartByClient, forKey: Self.chartByClientKey); onChange?() }
    }
    /// Nachfrage „noch aktuell?“ alle n Minuten Laufzeit desselben Timers; 0 = nie
    @Published var runningReminderMinutes: Int = 0 {
        didSet {
            // nur bei Abweichung neu setzen, sonst Endlosrekursion beim Schreiben per Key-Path
            if !(0...480).contains(runningReminderMinutes) { runningReminderMinutes = min(max(runningReminderMinutes, 0), 480) }
            UserDefaults.standard.set(runningReminderMinutes, forKey: Self.runningReminderKey)
        }
    }
    /// Nachfrage „jetzt tracken?“ alle n Minuten ohne laufenden Timer; 0 = nie
    @Published var idleReminderMinutes: Int = 0 {
        didSet {
            // nur bei Abweichung neu setzen, sonst Endlosrekursion beim Schreiben per Key-Path
            if !(0...480).contains(idleReminderMinutes) { idleReminderMinutes = min(max(idleReminderMinutes, 0), 480) }
            UserDefaults.standard.set(idleReminderMinutes, forKey: Self.idleReminderKey)
        }
    }
    /// Zeitfenster für Nachfragen je Wochentag (`Calendar`-Zählung:
    /// 1 = Sonntag … 7 = Samstag); fehlt ein Tag, ist er aus
    @Published var reminderDays: [Int: DayWindow] = [:] {
        didSet {
            let plist = Dictionary(uniqueKeysWithValues: reminderDays.map { (String($0.key), [$0.value.start, $0.value.end]) })
            UserDefaults.standard.set(plist, forKey: Self.reminderDaysKey)
        }
    }
    /// Warnungen bei erreichter Tageszeit (Sekunden); das Einstellungsfenster sortiert sie aufsteigend
    @Published var warnings: [Int] = [] {
        didSet { UserDefaults.standard.set(warnings, forKey: Self.warningsKey) }
    }

    /// zu Beginn von Kalender-Terminen nachfragen, ob der Timer wechseln soll
    @Published var meetingReminders: Bool = false {
        didSet { UserDefaults.standard.set(meetingReminders, forKey: Self.meetingRemindersKey) }
    }
    /// so viele Minuten vor Meeting-Beginn nachfragen (0 = zum Start)
    @Published var meetingLeadMinutes: Int = 0 {
        didSet {
            // nur bei Abweichung neu setzen, sonst Endlosrekursion beim Schreiben per Key-Path
            if !(0...30).contains(meetingLeadMinutes) { meetingLeadMinutes = min(max(meetingLeadMinutes, 0), 30) }
            UserDefaults.standard.set(meetingLeadMinutes, forKey: Self.meetingLeadKey)
        }
    }
    /// vor Meeting-Ende nachfragen, ob der Timer wechseln soll
    @Published var meetingBeforeEndReminders: Bool = false {
        didSet { UserDefaults.standard.set(meetingBeforeEndReminders, forKey: Self.meetingBeforeEndKey) }
    }
    /// so viele Minuten vor Meeting-Ende nachfragen (0 = zum Ende)
    @Published var meetingBeforeEndMinutes: Int = 0 {
        didSet {
            // nur bei Abweichung neu setzen, sonst Endlosrekursion beim Schreiben per Key-Path
            if !(0...30).contains(meetingBeforeEndMinutes) { meetingBeforeEndMinutes = min(max(meetingBeforeEndMinutes, 0), 30) }
            UserDefaults.standard.set(meetingBeforeEndMinutes, forKey: Self.meetingBeforeEndMinutesKey)
        }
    }
    /// nach Meeting-Ende nachfragen, ob der Timer wechseln soll
    @Published var meetingAfterEndReminders: Bool = false {
        didSet { UserDefaults.standard.set(meetingAfterEndReminders, forKey: Self.meetingAfterEndKey) }
    }
    /// so viele Minuten nach Meeting-Ende nachfragen (0 = zum Ende)
    @Published var meetingAfterEndMinutes: Int = 0 {
        didSet {
            // nur bei Abweichung neu setzen, sonst Endlosrekursion beim Schreiben per Key-Path
            if !(0...30).contains(meetingAfterEndMinutes) { meetingAfterEndMinutes = min(max(meetingAfterEndMinutes, 0), 30) }
            UserDefaults.standard.set(meetingAfterEndMinutes, forKey: Self.meetingAfterEndMinutesKey)
        }
    }
    /// Schalter und Zeitabstand (Minuten) der Meeting-Nachfrage zu `moment`
    func meetingReminder(_ moment: MeetingWatcher.Moment) -> (enabled: Bool, minutes: Int) {
        switch moment {
        case .start: (meetingReminders, meetingLeadMinutes)
        case .beforeEnd: (meetingBeforeEndReminders, meetingBeforeEndMinutes)
        case .afterEnd: (meetingAfterEndReminders, meetingAfterEndMinutes)
        }
    }
    /// irgendeine Meeting-Nachfrage aktiv (Kalenderzugriff nötig)
    var anyMeetingReminder: Bool {
        meetingReminders || meetingBeforeEndReminders || meetingAfterEndReminders
    }
    /// abgewählte Kalender (`calendarIdentifier`); neue Kalender zählen automatisch mit
    @Published var meetingExcludedCalendars: Set<String> = [] {
        didSet { UserDefaults.standard.set(Array(meetingExcludedCalendars), forKey: Self.meetingExcludedKey) }
    }

    /// Nachfragen zu diesem Zeitpunkt erlaubt (Wochentag und Uhrzeit)?
    func remindersActive(at date: Date, calendar: Calendar = .current) -> Bool {
        reminderWindowContains(date, days: reminderDays, calendar: calendar)
    }

    /// beim Start und alle 24 h auf GitHub nach einer neuen Version suchen
    @Published var autoUpdateCheck: Bool = false {
        didSet { UserDefaults.standard.set(autoUpdateCheck, forKey: Self.autoUpdateCheckKey); onChange?() }
    }
    /// aktive Projekte vom Server (setzt der AppController nach dem Laden)
    @Published var projects: [ProjectWithClient] = []
    /// aktuell in der Pill gezeigte Kürzel je Kunden- bzw. Projekt-ID (Platzhalter im Kürzel-Feld)
    @Published var shownAbbreviations: [String: String] = [:]

    /// Pill und Dropdown neu aufbauen
    var onChange: (() -> Void)?
    /// Notification zur Probe zeigen (setzt der AppController)
    var preview: ((NotificationPreview) -> Void)?
    /// Projektfarbe in Solidtime speichern und Projekte neu laden (setzt der AppController)
    var saveProjectColor: ((Project, String) async throws -> Void)?

    init() {
        load()
    }

    /// Schlüssel und Werttyp aller Einstellungen für Export/Import (`SettingsTransfer`).
    /// Zugangsdaten gehören nicht dazu (Tab „Solidtime“, Schlüsselbund).
    static let transferKeys: [String: SettingsTransfer.Kind] = [
        favoriteClientsKey: .strings, clientAbbreviationsKey: .stringMap, pinnedKey: .strings,
        hiddenKey: .strings, clientIconsKey: .stringMap, clientColorsKey: .stringMap,
        projectColorsKey: .stringMap, projectIconsKey: .stringMap, superStickyKey: .strings,
        projectAbbreviationsKey: .stringMap, workDaysKey: .int, weeklyHoursKey: .number,
        perWeekdayKey: .bool, weekdayHoursKey: .numberMap, autoUpdateCheckKey: .bool,
        chartByClientKey: .bool, runningReminderKey: .int, idleReminderKey: .int,
        reminderDaysKey: .intListMap, warningsKey: .ints, meetingRemindersKey: .bool,
        meetingLeadKey: .int, meetingExcludedKey: .strings, meetingBeforeEndKey: .bool,
        meetingBeforeEndMinutesKey: .int, meetingAfterEndKey: .bool, meetingAfterEndMinutesKey: .int,
    ]

    /// Alle Werte aus `UserDefaults` lesen (Start und nach einem Import), samt Migration alter Formate.
    func load() {
        let d = UserDefaults.standard
        favoriteClients = d.stringArray(forKey: Self.favoriteClientsKey) ?? []
        clientAbbreviations = d.dictionary(forKey: Self.clientAbbreviationsKey) as? [String: String] ?? [:]
        pinned = d.stringArray(forKey: Self.pinnedKey) ?? []
        hidden = Set(d.stringArray(forKey: Self.hiddenKey) ?? [])
        // Bis 2.0.0 waren `favoriteProjectIds` Chips in der Pill: einmalig als Super-Sticky übernehmen
        let favorites = d.stringArray(forKey: Self.pinnedKey) ?? []
        if d.object(forKey: Self.superStickyKey) == nil { d.set(favorites, forKey: Self.superStickyKey) }
        superSticky = d.stringArray(forKey: Self.superStickyKey) ?? []
        // Icons vor der Umstellung auf MDI waren SF-Symbol-Namen
        clientIcons = (d.dictionary(forKey: Self.clientIconsKey) as? [String: String] ?? [:])
            .compactMapValues(MDI.migrate)
        clientColors = d.dictionary(forKey: Self.clientColorsKey) as? [String: String] ?? [:]
        // früher lokal gespeicherte Hex-Farben entfallen: Projektfarben liegen jetzt in Solidtime
        projectColors = (d.dictionary(forKey: Self.projectColorsKey) as? [String: String] ?? [:])
            .filter { $0.value == Self.clientColorToken }
        projectIcons = d.dictionary(forKey: Self.projectIconsKey) as? [String: String] ?? [:]
        projectAbbreviations = d.dictionary(forKey: Self.projectAbbreviationsKey) as? [String: String] ?? [:]
        workDays = d.object(forKey: Self.workDaysKey) as? Int ?? 5
        weeklyHours = d.object(forKey: Self.weeklyHoursKey) as? Double ?? 40
        workTimePerWeekday = d.bool(forKey: Self.perWeekdayKey)
        if let plist = d.dictionary(forKey: Self.weekdayHoursKey) as? [String: Double] {
            weekdayHours = Dictionary(uniqueKeysWithValues: plist.compactMap { key, value in Int(key).map { ($0, value) } })
        } else {
            // Vorgabe aus der Wochenarbeitszeit: die ersten Arbeitstage ab Montag mit dem Tagessoll
            let days = d.object(forKey: Self.workDaysKey) as? Int ?? 5
            let hours = (d.object(forKey: Self.weeklyHoursKey) as? Double ?? 40) / Double(max(days, 1))
            weekdayHours = Dictionary(uniqueKeysWithValues: [2, 3, 4, 5, 6, 7, 1].prefix(days).map { ($0, hours) })
        }
        autoUpdateCheck = d.object(forKey: Self.autoUpdateCheckKey) as? Bool ?? true
        chartByClient = d.bool(forKey: Self.chartByClientKey)
        runningReminderMinutes = d.object(forKey: Self.runningReminderKey) as? Int ?? 15
        idleReminderMinutes = d.object(forKey: Self.idleReminderKey) as? Int ?? 15
        if let plist = d.dictionary(forKey: Self.reminderDaysKey) as? [String: [Int]] {
            reminderDays = Dictionary(uniqueKeysWithValues: plist.compactMap { key, value in
                guard let day = Int(key), value.count == 2 else { return nil }
                return (day, DayWindow(start: value[0], end: value[1]))
            })
        } else {
            // Mo–Fr 8:00–18:00
            reminderDays = Dictionary(uniqueKeysWithValues: (2...6).map { ($0, DayWindow(start: 8 * 60, end: 18 * 60)) })
        }
        warnings = (d.array(forKey: Self.warningsKey) as? [Int]
            ?? [6 * 3600 + 30 * 60, 7 * 3600 + 30 * 60, 7 * 3600 + 42 * 60, 8 * 3600]).sorted()
        meetingReminders = d.bool(forKey: Self.meetingRemindersKey)
        meetingLeadMinutes = d.object(forKey: Self.meetingLeadKey) as? Int ?? 1
        meetingExcludedCalendars = Set(d.stringArray(forKey: Self.meetingExcludedKey) ?? [])
        meetingBeforeEndReminders = d.bool(forKey: Self.meetingBeforeEndKey)
        meetingBeforeEndMinutes = d.object(forKey: Self.meetingBeforeEndMinutesKey) as? Int ?? 5
        meetingAfterEndReminders = d.bool(forKey: Self.meetingAfterEndKey)
        meetingAfterEndMinutes = d.object(forKey: Self.meetingAfterEndMinutesKey) as? Int ?? 5
    }

    /// Tagessoll in Sekunden (Wochenarbeitszeit / Arbeitstage)
    var dailyTargetSeconds: Int {
        Int(weeklyHours * 3600) / max(workDays, 1)
    }

    /// Tagessoll in Sekunden je Wochentag (1 = Sonntag); 0 = keine Soll-Linie
    var targetsByWeekday: [Int: Int] {
        Dictionary(uniqueKeysWithValues: (1...7).map { day in
            (day, workTimePerWeekday ? Int((weekdayHours[day] ?? 0) * 3600) : dailyTargetSeconds)
        })
    }

    /// Arbeitstage für den Schnitt: je Wochentag die Tage mit Soll, sonst die eingestellte Zahl
    var effectiveWorkDays: Int {
        workTimePerWeekday ? max(weekdayHours.values.filter { $0 > 0 }.count, 1) : workDays
    }

    // MARK: Farben und Icons

    /// MDI-Icon des Kunden; ohne eigene Wahl der Standard-Kreis.
    func clientIcon(_ id: String) -> String {
        clientIcons[id] ?? MDI.fallback
    }

    /// Eigene Farbe des Kunden; nil = Farbe seiner Projekte übernehmen.
    func clientColor(_ id: String) -> NSColor? {
        NSColor(hex: clientColors[id])
    }

    /// Eigenes Icon des Projekts, sonst das seines Kunden.
    func projectIcon(_ project: Project) -> String {
        projectIcons[project.id] ?? clientIcon(project.clientId ?? "")
    }

    /// Farbe aus Solidtime oder, falls gewählt, die eigene Farbe des Kunden.
    /// Hat der Kunde keine eigene Farbe, gilt auch bei „vom Kunden“ die aus Solidtime.
    func projectColor(_ project: Project) -> NSColor? {
        if projectColors[project.id] == Self.clientColorToken, let color = clientColor(project.clientId ?? "") {
            return color
        }
        return NSColor(hex: project.color)
    }

    // MARK: Sichtbarkeit (drei unabhängige Schalter)

    /// im Kunden-Dropdown und im Hauptpanel sichtbar
    func inDropdown(_ projectId: String) -> Bool { !hidden.contains(projectId) }
    /// oben im Dropdown angeheftet
    func isSticky(_ projectId: String) -> Bool { pinned.contains(projectId) }
    /// eigener Chip in der Pill
    func isSuperSticky(_ projectId: String) -> Bool { superSticky.contains(projectId) }

    func toggleDropdown(_ id: String) {
        if hidden.contains(id) { hidden.remove(id) } else { hidden.insert(id) }
    }

    func toggleSticky(_ id: String) {
        if pinned.contains(id) { pinned.removeAll { $0 == id } } else { pinned.append(id) }
    }

    func toggleSuperSticky(_ id: String) {
        if superSticky.contains(id) { superSticky.removeAll { $0 == id } } else { superSticky.append(id) }
    }

    /// Kunden der geladenen Projekte (id, Name) in Panel-Reihenfolge
    var clients: [(id: String, name: String)] { Self.clients(of: projects) }

    /// Kunden der Projekte (id, Name) in deren Reihenfolge, jeder einmal; "" = „Ohne Kunde“
    static func clients(of projects: [ProjectWithClient]) -> [(id: String, name: String)] {
        var seen = Set<String>()
        return projects.compactMap { p in
            let id = p.project.clientId ?? ""
            guard seen.insert(id).inserted else { return nil }
            return (id, p.clientName.isEmpty ? "Ohne Kunde" : p.clientName)
        }
    }

    func abbreviation(forProject id: String) -> String? {
        projectAbbreviations[id].flatMap { $0.isEmpty ? nil : $0 }
    }

    func abbreviation(forClient id: String) -> String? {
        clientAbbreviations[id].flatMap { $0.isEmpty ? nil : $0 }
    }

    func toggleClient(_ id: String) {
        if favoriteClients.contains(id) {
            favoriteClients.removeAll { $0 == id }
        } else {
            favoriteClients.append(id)
        }
    }
}

// MARK: - Bindings für die Tabs

extension SettingsStore {
    /// Ganzzahl-Einstellung als `Double` für `NumberField` (gerundet zurückgeschrieben)
    fileprivate func number(_ key: ReferenceWritableKeyPath<SettingsStore, Int>) -> Binding<Double> {
        Binding(get: { Double(self[keyPath: key]) }, set: { self[keyPath: key] = Int($0.rounded()) })
    }

    /// Eintrag `id` einer Zuordnung wie `clientColors`; nil entfernt ihn
    fileprivate func entry(_ key: ReferenceWritableKeyPath<SettingsStore, [String: String]>, _ id: String) -> Binding<String?> {
        Binding(get: { self[keyPath: key][id] }, set: { self[keyPath: key][id] = $0 })
    }

    /// Kürzel-Feld: ohne Leerzeichen am Rand gespeichert, leer = automatisch (Eintrag entfernt)
    fileprivate func abbreviation(_ key: ReferenceWritableKeyPath<SettingsStore, [String: String]>, _ id: String) -> Binding<String> {
        Binding(
            get: { self[keyPath: key][id] ?? "" },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespaces)
                self[keyPath: key][id] = trimmed.isEmpty ? nil : trimmed
            }
        )
    }
}


/// Fenster „Einstellungen“ mit Tabs in der Toolbar (wie die Systemeinstellungen
/// älterer macOS-Apps); wird beim ersten Öffnen erzeugt und danach wiederverwendet.
@MainActor
final class SettingsWindow {
    private var window: NSWindow?
    private let store: SettingsStore
    private let updates: UpdateChecker
    private let connection: ConnectionModel
    private let meetings: MeetingWatcher
    private let history: HistoryModel
    private var tabs: NSTabViewController?

    init(
        store: SettingsStore, updates: UpdateChecker, connection: ConnectionModel, meetings: MeetingWatcher,
        history: HistoryModel
    ) {
        self.store = store
        self.updates = updates
        self.connection = connection
        self.meetings = meetings
        self.history = history
    }

    /// Öffnet das Fenster; `tab` wählt einen Tab (0 = Solidtime).
    func show(tab: Int? = nil) {
        if window == nil {
            let tabs = NSTabViewController()
            tabs.tabStyle = .toolbar
            let pages: [(String, String, AnyView)] = [
                ("Solidtime", "network", AnyView(ConnectionTab(model: connection))),
                ("Kunden", "person.2", AnyView(ClientsTab(store: store))),
                ("Projekte", "folder", AnyView(ProjectsTab(store: store))),
                ("Arbeitszeit", "clock", AnyView(WorkTimeTab(store: store, history: history))),
                ("Benachrichtigungen", "bell", AnyView(NotificationsTab(store: store))),
                ("Meetings", "calendar", AnyView(MeetingsTab(store: store, meetings: meetings))),
                ("Allgemein", "gearshape", AnyView(GeneralTab(store: store, updates: updates))),
            ]
            for (title, symbol, view) in pages {
                let host = NSHostingController(rootView: view)
                // Fenstergröße bleibt beim Tabwechsel gleich
                host.sizingOptions = []
                host.title = title
                let item = NSTabViewItem(viewController: host)
                item.label = title
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
                tabs.addTabViewItem(item)
            }
            self.tabs = tabs
            let w = NSWindow(contentViewController: tabs)
            w.styleMask = [.titled, .closable, .resizable]
            w.toolbarStyle = .preference
            w.setContentSize(NSSize(width: 520, height: 560))
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        if let tab { tabs?.selectedTabViewItemIndex = tab }
        // Menubar-App ohne Dock-Icon: explizit nach vorne holen
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        // kein Fokus im ersten Kürzel-Feld, sonst ändert ein Tastendruck das Kürzel
        DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(nil) }
    }

    /// Offenes Fenster vor andere Fenster holen (Klick auf die Pill), ohne es zu öffnen.
    func bringToFront() {
        guard let window, window.isVisible else { return }
        window.orderFrontRegardless()
    }
}

// MARK: - Tabs

/// Zugang zur Solidtime-Instanz: URL, API-Token (Schlüsselbund), Organisation.
private struct ConnectionTab: View {
    @ObservedObject var model: ConnectionModel
    @State private var confirmSwitch = false

    var body: some View {
        Form {
            Section {
                TextField("URL", text: $model.url, prompt: Text("https://time.example.com"))
                SecureField("API-Token", text: $model.token, prompt: Text("Token einfügen"))
                if model.organizations.count > 1 {
                    Picker("Organisation", selection: $model.orgId) {
                        ForEach(model.organizations, id: \.id) { org in Text(org.name).tag(org.id) }
                    }
                }
            } header: {
                Text("Solidtime-Instanz")
            } footer: {
                FooterText("Das API-Token erzeugst du in Solidtime unter Profil › API-Tokens. Es liegt verschlüsselt im macOS-Schlüsselbund, URL und Organisation in den Einstellungen dieses Macs.")
            }

            Section {
                HStack(spacing: 8) {
                    Button("Verbindung testen") { Task { await model.test() } }
                        .disabled(model.state == .testing)
                    if model.state == .testing { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Speichern") {
                        if model.changesInstance && model.pendingCount() > 0 {
                            confirmSwitch = true
                        } else {
                            model.save()
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canSave)
                }
                status
            } footer: {
                FooterText("Speichern geht erst nach einem erfolgreichen Test.")
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "Instanz wechseln?", isPresented: $confirmSwitch
        ) {
            Button("Wechseln und verwerfen", role: .destructive) { model.save() }
        } message: {
            Text("\(model.pendingCount()) offline gemerkte Start/Stopp-Aktionen sind noch nicht übertragen und gehen verloren.")
        }
    }

    @ViewBuilder private var status: some View {
        switch model.state {
        case .idle, .testing:
            EmptyView()
        case .ok(let text):
            Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        case .failed(let text):
            Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }
}

/// Kunden in der Pill (sortierbar) und übrige Kunden, je mit Icon und Kürzel.
private struct ClientsTab: View {
    @ObservedObject var store: SettingsStore
    /// gerade per Drag & Drop verschobener Kunde
    @State private var dragging: String?

    private var favoriteClients: [(id: String, name: String)] {
        store.favoriteClients.compactMap { id in store.clients.first(where: { $0.id == id }) }
    }

    private var otherClients: [(id: String, name: String)] {
        store.clients.filter { !store.favoriteClients.contains($0.id) }
    }

    var body: some View {
        Form {
            Section {
                if favoriteClients.isEmpty {
                    Text("Noch keine Kunden – unten per Stern hinzufügen.").foregroundStyle(.secondary)
                }
                ForEach(favoriteClients, id: \.id) { c in
                    ClientRow(store: store, clientId: c.id, name: c.name, ordering: true)
                        .onDrag {
                            dragging = c.id
                            return NSItemProvider(object: c.id as NSString)
                        }
                        .onDrop(of: [.text], delegate: FavoriteDropDelegate(
                            target: c.id, store: store, dragging: $dragging
                        ))
                }
            } header: {
                Text("In der Leiste")
            } footer: {
                FooterText("Reihenfolge per Ziehen = Reihenfolge in der Pill. Heute gebuchte Kunden erscheinen dahinter.")
            }

            Section {
                // ein leerer Abschnitt zieht die nächste Überschrift zu sich
                if store.projects.isEmpty {
                    Text("Kunden werden geladen …").foregroundStyle(.secondary)
                } else if otherClients.isEmpty {
                    Text("Alle Kunden sind in der Leiste.").foregroundStyle(.secondary)
                }
                ForEach(otherClients, id: \.id) { c in
                    ClientRow(store: store, clientId: c.id, name: c.name)
                }
            } header: {
                Text("Weitere Kunden")
            } footer: {
                FooterText("Stern = in der Leiste anzeigen. Farbe und Icon gelten für alle Projekte des Kunden, sofern ein Projekt keine eigenen hat.")
            }
        }
        .formStyle(.grouped)
    }
}

/// Projekte nach Kunden gruppiert: Farbe, Icon und Sticky-Stufe.
private struct ProjectsTab: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        Form {
            Section {
                LegendRow(icon: "form-dropdown", title: "Dropdown", text: "Im Kunden-Dropdown und im Hauptpanel sichtbar.")
                LegendRow(icon: "star-outline", title: "Sticky", text: "Oben im Dropdown angeheftet.")
                LegendRow(
                    icon: "star", title: "Super-Sticky",
                    text: "Eigener Chip in der Pill – Klick startet oder stoppt den Timer."
                )
            } footer: {
                FooterText("Die drei Schalter sind unabhängig voneinander. Ohne „Dropdown“ fehlt das Projekt in Dropdown und Hauptpanel (außer sein Timer läuft).")
            }

            if store.projects.isEmpty {
                Section { Text("Projekte werden geladen …").foregroundStyle(.secondary) }
            }
            ForEach(store.clients, id: \.id) { client in
                Section {
                    ForEach(store.projects.filter { ($0.project.clientId ?? "") == client.id }, id: \.project.id) { p in
                        ProjectRow(store: store, project: p.project)
                    }
                } header: {
                    HStack(spacing: 6) {
                        MDIIcon(name: store.clientIcon(client.id), size: 13)
                            .foregroundStyle(Color(nsColor: store.clientColor(client.id) ?? .secondaryLabelColor))
                        Text(client.name)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Erklärung einer Sticky-Stufe mit ihrem Symbol.
private struct LegendRow: View {
    let icon: String
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            MDIIcon(name: icon, size: 15).foregroundStyle(.secondary).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
            Text(title).fontWeight(.medium).frame(width: 90, alignment: .leading)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Arbeitstage und Wochenarbeitszeit; daraus Tagessoll und Schnitt.
private struct WorkTimeTab: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var history: HistoryModel

    private var lastWeek: Date {
        isoCalendar.date(byAdding: .weekOfYear, value: -1, to: isoWeekStart(Date()))!
    }

    var body: some View {
        Form {
            Section {
                Picker("Sollarbeitszeit", selection: $store.workTimePerWeekday) {
                    Text("Pro Woche").tag(false)
                    Text("Je Wochentag").tag(true)
                }
                .pickerStyle(.segmented)
            }

            if store.workTimePerWeekday {
                perWeekday
            } else {
                perWeek
            }

            Section {
                Picker("Balken färben nach", selection: $store.chartByClient) {
                    Text("Projekt").tag(false)
                    Text("Kunde").tag(true)
                }
                .pickerStyle(.segmented)
                preview
            } header: {
                Text("Diagramme")
            } footer: {
                FooterText("Kunde: Zeiten aller Projekte eines Kunden ergeben einen Abschnitt in der Kundenfarbe.")
            }
        }
        .formStyle(.grouped)
        .onAppear { history.preload(week: lastWeek) }
    }

    /// Sollstunden je Wochentag; 0 h = frei
    @ViewBuilder private var perWeekday: some View {
        Section {
            ForEach(NotificationsTab.weekdays, id: \.number) { day in
                LabeledContent(day.label) {
                    NumberField(
                        value: Binding(
                            get: { store.weekdayHours[day.number] ?? 0 },
                            set: { store.weekdayHours[day.number] = min(max($0, 0), 24) }
                        ),
                        unit: "h", range: 0...24, step: 0.5, fraction: 0...2
                    )
                }
            }
        } footer: {
            FooterText("0 h = frei. Erscheint je Tag als rote Linie in den Diagrammen. Der Schnitt pro Arbeitstag teilt die Wochensumme durch die Tage mit Soll.")
        }

        Section {
            LabeledContent("Wochenarbeitszeit") {
                Text("\(formatDuration(Int(store.weekdayHours.values.reduce(0, +) * 3600))) h").monospacedDigit()
            }
            LabeledContent("Arbeitstage") {
                Text("\(store.weekdayHours.values.filter { $0 > 0 }.count)").monospacedDigit()
            }
        }
    }

    /// Wochenarbeitszeit gleichmäßig auf die Arbeitstage verteilt
    @ViewBuilder private var perWeek: some View {
        Section {
            LabeledContent("Arbeitstage pro Woche") {
                NumberField(value: store.number(\.workDays), unit: "Tage", range: 1...7, step: 1)
            }
            LabeledContent("Wochenarbeitszeit") {
                NumberField(value: $store.weeklyHours, unit: "h", range: 0...80, step: 0.5, fraction: 0...2)
            }
        } footer: {
            FooterText("Der Schnitt pro Arbeitstag teilt die Wochensumme durch die Arbeitstage.")
        }

        Section {
            LabeledContent("Tagessoll") {
                Text(store.weeklyHours > 0 ? "\(formatDuration(store.dailyTargetSeconds)) h" : "–")
                    .monospacedDigit()
            }
        } footer: {
            FooterText("Wochenarbeitszeit ÷ Arbeitstage. Erscheint als rote Linie in den Diagrammen; 0 h blendet sie aus.")
        }
    }

    /// Vorwoche als Beispiel; nur wenn dort Zeiten gebucht sind
    @ViewBuilder private var preview: some View {
        if let week = history.weeks[lastWeek] {
            let days = (0..<7).map { isoCalendar.date(byAdding: .day, value: $0, to: lastWeek)! }
            if days.contains(where: { !(week[$0] ?? [:]).isEmpty }) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Beispiel: Vorwoche").font(.caption).foregroundStyle(.secondary)
                    WeekChart(
                        days: days.map { ($0, history.segments(week[$0] ?? [:])) },
                        today: history.today, target: history.target,
                        onSelect: { _ in }
                    )
                    .frame(width: MenuHeader.width)
                    .frame(maxWidth: .infinity)
                }
                .padding(.vertical, 4)
            }
        } else if history.preloading.contains(lastWeek) {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity)
        }
    }

}

/// Nachfragen (mit/ohne Timer), Warnungen bei erreichter Tageszeit und die Zeitfenster je Wochentag.
private struct NotificationsTab: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    HStack(spacing: 8) {
                        NumberField(value: store.number(\.runningReminderMinutes), unit: "Min", range: 0...480, step: 5)
                        PreviewButton { store.preview?(.running) }
                    }
                } label: {
                    // zweiter Text = Untertitel in eigener Zeile (Form-Stil), bricht sauber um
                    Text("Timer läuft")
                    Text("„") + Text("Projekt").italic() + Text(" läuft seit \(store.runningReminderMinutes) Min – noch aktuell?“")
                }
                LabeledContent {
                    HStack(spacing: 8) {
                        NumberField(value: store.number(\.idleReminderMinutes), unit: "Min", range: 0...480, step: 5)
                        PreviewButton { store.preview?(.idle) }
                    }
                } label: {
                    Text("Kein Timer läuft")
                    Text("„Kein Timer läuft – jetzt tracken?“")
                }
            } header: {
                Text("Nachfragen")
            } footer: {
                FooterText("Mit Ton, nach so vielen Minuten Laufzeit desselben Timers bzw. in diesem Abstand ohne Timer. 0 Min = nie.")
            }

            Section {
                ForEach(Self.weekdays, id: \.number) { day in
                    let window = store.reminderDays[day.number]
                    HStack(spacing: 6) {
                        // Name mit fester Breite statt Toggle-Label: sonst bricht „Donnerstag“ um
                        Text(day.label).lineLimit(1).frame(width: 90, alignment: .leading)
                        Toggle(day.label, isOn: Binding(
                            get: { window != nil },
                            set: { on in
                                store.reminderDays[day.number] = on
                                    ? Self.lastWindow(store.reminderDays) : nil
                            }
                        ))
                        .labelsHidden()
                        Spacer()
                        Text("von").foregroundStyle(.secondary)
                        TimeOfDayPicker(seconds: edge(day.number, \.start))
                        Text("bis").foregroundStyle(.secondary)
                        TimeOfDayPicker(seconds: edge(day.number, \.end))
                    }
                    .opacity(window == nil ? 0.5 : 1)
                }
            } header: {
                Text("Wann nachfragen")
            } footer: {
                FooterText("Nachfragen kommen nur an eingeschalteten Tagen im Zeitfenster. „bis“ früher als „von“: Fenster reicht über Mitternacht.")
            }
            Section {
                ForEach(store.warnings.indices, id: \.self) { i in
                    HStack {
                        Text("Bei")
                        // Index prüfen: Nach dem Entfernen fragt SwiftUI die alte Zeile evtl. noch einmal ab
                        TimeOfDayPicker(seconds: Binding(
                            get: { store.warnings.indices.contains(i) ? store.warnings[i] : 0 },
                            set: { if store.warnings.indices.contains(i) { store.warnings[i] = $0 } }
                        ))
                        Text("Std erfasst").foregroundStyle(.secondary)
                        Spacer()
                        PreviewButton { if store.warnings.indices.contains(i) { store.preview?(.warning(store.warnings[i])) } }
                        Button {
                            if store.warnings.indices.contains(i) { store.warnings.remove(at: i) }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Warnung entfernen")
                    }
                }
                Button("Warnung hinzufügen") {
                    store.warnings.append(min((store.warnings.max() ?? 7 * 3600) + 30 * 60, 23 * 3600 + 59 * 60))
                }
            } header: {
                Text("Warnungen")
            } footer: {
                FooterText("Einmal pro Tag und Schwelle, solange ein Timer läuft: „Heute schon 8:00 Std erfasst, Timer läuft noch“. Gilt an allen Tagen und zu jeder Uhrzeit.")
            }
            // nach Zeit sortieren, 1 s nach der letzten Änderung: sofort würde die Zeile beim Tippen springen
            .task(id: store.warnings) {
                guard store.warnings != store.warnings.sorted() else { return }
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                withAnimation { store.warnings.sort() }
            }

        }
        .formStyle(.grouped)
    }

    /// Wochentage in deutscher Reihenfolge (`Calendar`-Zählung: 1 = Sonntag)
    static let weekdays: [(number: Int, label: String)] = [
        (2, "Montag"), (3, "Dienstag"), (4, "Mittwoch"), (5, "Donnerstag"), (6, "Freitag"), (7, "Samstag"), (1, "Sonntag"),
    ]

    /// Vorgabe beim Einschalten eines Tages: Fenster des letzten eingeschalteten Tages, sonst 8–18 Uhr
    private static func lastWindow(_ days: [Int: DayWindow]) -> DayWindow {
        weekdays.reversed().compactMap { days[$0.number] }.first ?? DayWindow(start: 8 * 60, end: 18 * 60)
    }

    /// Beginn bzw. Ende eines Tagesfensters als Sekunden für `TimeOfDayPicker`;
    /// ändern schaltet den Tag ein
    private func edge(_ day: Int, _ key: WritableKeyPath<DayWindow, Int>) -> Binding<Int> {
        Binding(
            get: { (store.reminderDays[day] ?? Self.lastWindow(store.reminderDays))[keyPath: key] * 60 },
            set: {
                var window = store.reminderDays[day] ?? Self.lastWindow(store.reminderDays)
                window[keyPath: key] = $0 / 60
                store.reminderDays[day] = window
            }
        )
    }
}

/// Nachfrage zu Beginn und Ende von Kalender-Terminen: Zugriff, Zeitabstände, Kalenderauswahl.
private struct MeetingsTab: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var meetings: MeetingWatcher

    /// Schalter, der beim Einschalten den Kalenderzugriff anfragt; davor der Vorschau-Knopf
    private func toggle(
        _ title: String, _ value: ReferenceWritableKeyPath<SettingsStore, Bool>, preview: MeetingWatcher.Moment
    ) -> some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                PreviewButton { store.preview?(.meeting(preview)) }
                Toggle(title, isOn: Binding(
                    get: { store[keyPath: value] },
                    set: { on in
                        store[keyPath: value] = on
                        if on && !meetings.authorized { Task { await meetings.requestAccess() } }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
        }
    }

    /// Minutenfeld 0–30
    private func minutes(_ title: String, _ value: ReferenceWritableKeyPath<SettingsStore, Int>) -> some View {
        LabeledContent(title) {
            NumberField(value: store.number(value), unit: "Min", range: 0...30, step: 1)
        }
    }

    var body: some View {
        Form {
            Section {
                toggle("Bei Meeting-Beginn nachfragen", \.meetingReminders, preview: .start)
                if store.meetingReminders && meetings.authorized {
                    minutes("Vor Beginn", \.meetingLeadMinutes)
                }
                toggle("Vor Meeting-Ende nachfragen", \.meetingBeforeEndReminders, preview: .beforeEnd)
                if store.meetingBeforeEndReminders && meetings.authorized {
                    minutes("Vor Ende", \.meetingBeforeEndMinutes)
                }
                toggle("Nach Meeting-Ende nachfragen", \.meetingAfterEndReminders, preview: .afterEnd)
                if store.meetingAfterEndReminders && meetings.authorized {
                    minutes("Nach Ende", \.meetingAfterEndMinutes)
                }
            } header: {
                Text("Meetings")
            } footer: {
                FooterText("Notification mit Ton „Meeting … – Task wechseln?“: Klick öffnet das Hauptpanel, der Knopf stoppt den laufenden Timer. Ganztägige, abgesagte und abgelehnte Termine zählen nicht. Gilt an allen Tagen.")
            }

            if store.anyMeetingReminder {
                Section("Kalender") {
                    if meetings.denied {
                        HStack {
                            Label("Kein Zugriff auf den Kalender", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Spacer()
                            Button("Systemeinstellungen …") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                            }
                        }
                    } else if !meetings.authorized {
                        Button("Zugriff auf Kalender erlauben …") { Task { await meetings.requestAccess() } }
                    } else {
                        ForEach(meetings.calendars) { cal in
                            Toggle(isOn: Binding(
                                get: { !store.meetingExcludedCalendars.contains(cal.id) },
                                set: { on in
                                    if on { store.meetingExcludedCalendars.remove(cal.id) } else { store.meetingExcludedCalendars.insert(cal.id) }
                                }
                            )) {
                                HStack(spacing: 6) {
                                    Circle().fill(Color(cgColor: cal.color ?? CGColor(gray: 0.5, alpha: 1))).frame(width: 9, height: 9)
                                    Text(cal.title)
                                    Text(cal.source).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Notification-Arten mit Vorschau-Knopf in den Einstellungen
enum NotificationPreview {
    case running, idle, update
    /// Warnung bei dieser Tageszeit (Sekunden)
    case warning(Int)
    case meeting(MeetingWatcher.Moment)
}

/// Zeigt die zugehörige Notification sofort zur Probe.
private struct PreviewButton: View {
    let action: () -> Void

    var body: some View {
        Button("Vorschau", action: action)
            .controlSize(.small)
            .help("Notification jetzt zur Probe zeigen")
    }
}

/// Zeitfenster eines Tages in Minuten seit Mitternacht (`end` exklusiv)
struct DayWindow: Equatable, Sendable {
    var start: Int
    var end: Int
}

/// Stunden:Minuten (0:00–23:59) als Feld mit Pfeilen; Wert in Sekunden.
private struct TimeOfDayPicker: View {
    @Binding var seconds: Int
    /// fester Tag ohne Zeitumstellung, damit Sekunden ↔ Uhrzeit eindeutig bleibt
    private static let reference = Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1))!

    var body: some View {
        DatePicker("", selection: Binding(
            get: { Self.reference.addingTimeInterval(TimeInterval(seconds)) },
            set: { seconds = max(Int($0.timeIntervalSince(Self.reference)) / 60 * 60, 0) }
        ), displayedComponents: .hourAndMinute)
        .labelsHidden()
        .datePickerStyle(.stepperField)
        .environment(\.locale, Locale(identifier: "de_DE"))
    }
}

/// Liegt `date` im Zeitfenster seines Wochentags (`days`: 1 = Sonntag … 7 = Samstag)?
/// Ist `end` ≤ `start`, reicht das Fenster über Mitternacht in den Folgetag.
func reminderWindowContains(_ date: Date, days: [Int: DayWindow], calendar: Calendar) -> Bool {
    let c = calendar.dateComponents([.weekday, .hour, .minute], from: date)
    let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
    let weekday = c.weekday ?? 0
    if let w = days[weekday] {
        if w.start < w.end ? (minute >= w.start && minute < w.end) : minute >= w.start { return true }
    }
    // Rest eines Fensters vom Vortag, das über Mitternacht reicht
    if let w = days[weekday == 1 ? 7 : weekday - 1], w.end <= w.start, minute < w.end { return true }
    return false
}

/// Autostart, Version, Update-Check und Link zum Repository.
private struct GeneralTab: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var updates: UpdateChecker
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchError: String?
    /// Ergebnis von Export/Import (Text, Fehler?)
    @State private var transferResult: (text: String, failed: Bool)?

    var body: some View {
        Form {
            Section {
                Toggle("Beim Anmelden starten", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in setLaunchAtLogin(on) }
                if let launchError {
                    Text(launchError).font(.caption).foregroundStyle(.red)
                }
            } footer: {
                FooterText("Auch unter Systemeinstellungen › Allgemein › Anmeldeobjekte.")
            }

            Section {
                HStack(spacing: 8) {
                    Button("Exportieren …", action: exportSettings)
                    Button("Importieren …", action: importSettings)
                    Spacer()
                }
                if let transferResult {
                    Label(
                        transferResult.text,
                        systemImage: transferResult.failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                    )
                    .foregroundStyle(transferResult.failed ? .red : .green)
                    .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Einstellungen sichern")
            } footer: {
                FooterText("JSON-Datei mit Kunden, Projekten, Arbeitszeit, Benachrichtigungen und Meetings. URL, Organisation und API-Token sind nicht enthalten. Beim Import bleiben Werte, die in der Datei fehlen, unverändert.")
            }

            Section("Über") {
                LabeledContent("Version") { Text(AppVersion.text).textSelection(.enabled) }
                Toggle("Automatisch nach Updates suchen", isOn: $store.autoUpdateCheck)
                    .help("Beim Start und alle 24 Stunden auf GitHub prüfen")
                LabeledContent("Updates") {
                    HStack(spacing: 8) {
                        updateStatus
                        Button("Jetzt prüfen") { Task { await updates.check() } }
                            .disabled(updates.state == .checking)
                        PreviewButton { store.preview?(.update) }
                    }
                }
                LabeledContent("Quellcode und Releases") {
                    Link("GitHub", destination: UpdateChecker.repoURL)
                }
            }

            Section {
                LabeledContent("Urheber") {
                    Link("© 2026 Karsten Krohn", destination: URL(string: "https://github.com/krohn")!)
                }
                LabeledContent("Lizenz") {
                    Link("GNU GPL v3.0", destination: URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!)
                }
                LabeledContent("Icons") {
                    Link(
                        "Material Design Icons · Apache-2.0",
                        destination: URL(string: "https://pictogrammers.com/library/mdi/")!
                    )
                }
            } header: {
                Text("Rechtliches")
            } footer: {
                FooterText("SolidtimeBar ist freie Software: Du darfst sie unter den Bedingungen der GNU General Public License v3 weitergeben und verändern. Sie wird ohne jede Gewährleistung bereitgestellt.")
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var updateStatus: some View {
        switch updates.state {
        case .idle:
            Text("Noch nicht geprüft").foregroundStyle(.secondary)
        case .checking:
            ProgressView().controlSize(.small)
        case .upToDate:
            Label("Aktuell", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .available(let version, let url):
            Link(destination: url) {
                Label("Version \(version) verfügbar", systemImage: "arrow.down.circle.fill")
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .lineLimit(1)
                .help(message)
        }
    }

    /// Einstellungen als JSON-Datei speichern (Dateidialog).
    private func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "SolidtimeBar-Einstellungen-\(Date().formatted(.iso8601.year().month().day())).json"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SettingsTransfer.export().write(to: url, options: .atomic)
            transferResult = ("Gespeichert: \(url.lastPathComponent)", false)
        } catch {
            transferResult = ("Export fehlgeschlagen: \(error.localizedDescription)", true)
        }
    }

    /// JSON-Datei wählen, nach Rückfrage übernehmen.
    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let alert = NSAlert()
        alert.messageText = "Einstellungen importieren?"
        alert.informativeText = "Die Werte aus „\(url.lastPathComponent)“ ersetzen die aktuellen Einstellungen. Zugangsdaten bleiben unverändert."
        alert.addButton(withTitle: "Importieren")
        alert.addButton(withTitle: "Abbrechen")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let count = try store.importSettings(try Data(contentsOf: url))
            transferResult = (count == 1 ? "1 Wert übernommen" : "\(count) Werte übernommen", false)
        } catch {
            transferResult = ("Import fehlgeschlagen: \(error.localizedDescription)", true)
        }
    }

    /// Autostart per Login-Item (SMAppService) an-/ausschalten.
    private func setLaunchAtLogin(_ on: Bool) {
        let service = SMAppService.mainApp
        do {
            if on { try service.register() } else { try service.unregister() }
            launchError = nil
        } catch {
            launchError = "Autostart fehlgeschlagen: \(error.localizedDescription)"
        }
        // Muss der Nutzer erst in den Systemeinstellungen zustimmen, dorthin führen
        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
        launchAtLogin = service.status == .enabled
    }
}

// MARK: - Zeilen

/// Erklärung unter einem Abschnitt: klein, grau, zentriert.
private struct FooterText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// Zahl zum Eintippen, Einheit und Stepper; Einheit fester Breite, damit die Stepper fluchten.
private struct NumberField: View {
    @Binding var value: Double
    let unit: String
    let range: ClosedRange<Double>
    let step: Double
    var fraction: ClosedRange<Int> = 0...0

    var body: some View {
        HStack(spacing: 6) {
            TextField("", value: $value, format: .number.precision(.fractionLength(fraction)))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 60)
            Text(unit).foregroundStyle(.secondary).frame(width: 32, alignment: .leading)
            Stepper("", value: $value, in: range, step: step).labelsHidden()
        }
    }
}

/// Eine Kundenzeile: Name links; rechts Kürzel, Farbe, Icon und Stern (in der Pill).
private struct ClientRow: View {
    @ObservedObject var store: SettingsStore
    let clientId: String
    let name: String
    /// Griff zum Umsortieren (nur bei Kunden in der Leiste)
    var ordering = false

    /// Farbe des ersten Projekts als Vorschau für „von Projekten übernehmen“;
    /// in der Pill gilt dann das laufende bzw. meistgebuchte Projekt.
    private var projectColor: NSColor? {
        store.projects.first { ($0.project.clientId ?? "") == clientId }.flatMap { store.projectColor($0.project) }
    }

    var body: some View {
        let isFavorite = store.favoriteClients.contains(clientId)
        HStack(spacing: 8) {
            if ordering {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.tertiary)
                    .help("Ziehen, um die Reihenfolge in der Pill zu ändern")
            }
            Text(name).lineLimit(1)
            Spacer()

            TextField("Kürzel", text: store.abbreviation(\.clientAbbreviations, clientId), prompt: Text(store.shownAbbreviations[clientId] ?? "auto"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 90)
                .multilineTextAlignment(.center)
                .help("Kürzel in der Pill (leer = automatisch)")
            ColorPickerButton(
                hex: store.entry(\.clientColors, clientId),
                sources: [.init(label: "Von Projekten übernehmen", value: nil, color: projectColor)]
            )
            IconPickerButton(
                name: store.entry(\.clientIcons, clientId), inherited: MDI.fallback, inheritLabel: nil,
                color: Color(nsColor: store.clientColor(clientId) ?? projectColor ?? .secondaryLabelColor)
            )
            ToggleIcon(
                icon: isFavorite ? "star" : "star-outline", active: isFavorite,
                help: isFavorite ? "Aus der Leiste entfernen" : "In der Leiste anzeigen"
            ) {
                store.toggleClient(clientId)
            }
        }
    }

}

/// Eine Projektzeile: Name links; rechts Farbe, Icon und die drei Sticky-Stufen.
private struct ProjectRow: View {
    @ObservedObject var store: SettingsStore
    let project: Project

    var body: some View {
        let superSticky = store.isSuperSticky(project.id)
        HStack(spacing: 8) {
            Text(project.name).lineLimit(1)
                .foregroundStyle(store.inDropdown(project.id) || superSticky ? .primary : .secondary)
            Spacer()

            if superSticky {
                TextField(
                    "Pill-Text", text: store.abbreviation(\.projectAbbreviations, project.id),
                    prompt: Text(store.shownAbbreviations[project.id] ?? "auto")
                )
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 90)
                .multilineTextAlignment(.center)
                .help("Text im Chip der Pill (leer = automatisch)")
            }
            ColorPickerButton(
                hex: store.entry(\.projectColors, project.id),
                sources: [
                    .init(label: "Solidtime-Farbe", value: nil, color: NSColor(hex: project.color)),
                    .init(
                        label: "Vom Kunden übernehmen", value: SettingsStore.clientColorToken,
                        color: store.clientColor(project.clientId ?? "") ?? NSColor(hex: project.color)
                    ),
                ],
                saveCustom: { [store, project] color in try await store.saveProjectColor?(project, color) },
                note: "Palette und RGB ändern die Projektfarbe in Solidtime."
            )
            IconPickerButton(
                name: store.entry(\.projectIcons, project.id), inherited: store.clientIcon(project.clientId ?? ""),
                inheritLabel: "Vom Kunden übernehmen",
                color: Color(nsColor: store.projectColor(project) ?? .secondaryLabelColor)
            )
            // Abstand trennt Farbe/Icon optisch von den Sticky-Stufen
            HStack(spacing: 2) {
                ToggleIcon(
                    icon: "form-dropdown", active: store.inDropdown(project.id),
                    help: "Dropdown: im Kunden-Dropdown und im Hauptpanel sichtbar"
                ) { store.toggleDropdown(project.id) }
                ToggleIcon(
                    icon: "star-outline", active: store.isSticky(project.id),
                    help: "Sticky: oben im Dropdown angeheftet"
                ) { store.toggleSticky(project.id) }
                ToggleIcon(
                    icon: "star", active: superSticky, help: "Super-Sticky: eigener Chip in der Pill"
                ) { store.toggleSuperSticky(project.id) }
            }
            .padding(.leading, 12)
        }
    }

}

/// MDI-Symbol als Schalter: aktiv in Akzentfarbe, sonst blass.
private struct ToggleIcon: View {
    let icon: String
    let active: Bool
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            MDIIcon(name: icon, size: 16)
                .foregroundStyle(active ? Color.accentColor : Color.secondary.opacity(hover ? 0.9 : 0.45))
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(hover ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

/// Farbkreis; Klick öffnet die Wahl der Quelle, die Solidtime-Palette und eine Hex-Eingabe.
/// `hex` ist der Wert einer Quelle (nil = erste Quelle) oder eine eigene Farbe.
/// Mit `saveCustom` landet eine gewählte Farbe nicht in `hex`, sondern wird dort
/// gespeichert (Projekte: in Solidtime); danach gilt wieder die erste Quelle.
private struct ColorPickerButton: View {
    /// Farbe, die übernommen wird statt einer eigenen
    struct Source {
        let label: String
        /// gespeicherter Wert: nil oder ein Token wie `SettingsStore.clientColorToken`
        let value: String?
        let color: NSColor?
    }

    @Binding var hex: String?
    let sources: [Source]
    var saveCustom: ((String) async throws -> Void)?
    /// Hinweis unter Palette und Hex-Feld
    var note: String?
    @State private var open = false
    @State private var input = ""
    @State private var saving = false
    @State private var error: String?

    /// aktive Quelle; nil = eigene Farbe
    private var source: Source? { sources.first { $0.value == hex } }

    private var shown: NSColor { (source.map(\.color) ?? NSColor(hex: hex)) ?? .tertiaryLabelColor }

    var body: some View {
        Button { open.toggle() } label: {
            Circle()
                .fill(Color(nsColor: shown))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.2)))
                // eigene Farbe mit Ring markiert
                .overlay(Circle().strokeBorder(Color.primary.opacity(source == nil ? 0.7 : 0), lineWidth: 1.5).padding(-3))
                .frame(width: 14, height: 14)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(source.map { "Farbe: \($0.label)" } ?? "Eigene Farbe \(hex ?? "")")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Farbe", selection: Binding(
                    get: { source.map { $0.label } ?? "" },
                    set: { label in
                        if let picked = sources.first(where: { $0.label == label }) {
                            hex = picked.value
                        } else {
                            // eigene Farbe: mit der bisher gezeigten beginnen
                            hex = shown.hexString
                            input = hex ?? ""
                        }
                    }
                )) {
                    ForEach(sources, id: \.label) { s in
                        HStack(spacing: 6) {
                            Circle().fill(Color(nsColor: s.color ?? .tertiaryLabelColor)).frame(width: 10, height: 10)
                            Text(s.label)
                        }
                        .tag(s.label)
                    }
                    if saveCustom == nil { Text("Eigene Farbe").tag("") }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                Divider()
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(22), spacing: 6), count: 7), spacing: 6) {
                    ForEach(SettingsStore.palette, id: \.self) { color in
                        Button { apply(color) } label: {
                            Circle()
                                .fill(Color(nsColor: NSColor(hex: color)!))
                                .overlay(
                                    Circle().strokeBorder(Color.primary, lineWidth: shown.hexString == color ? 2 : 0)
                                        .padding(-3)
                                )
                                .frame(width: 18, height: 18)
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(color)
                    }
                }
                .disabled(saving)
                HStack(spacing: 6) {
                    Text("RGB").foregroundStyle(.secondary)
                    TextField("#rrggbb", text: $input)
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                        .frame(width: 100)
                        .onSubmit { normalizedHex(input).map(apply) }
                    Button("Setzen") { normalizedHex(input).map(apply) }
                        .disabled(normalizedHex(input) == nil || saving)
                    if saving { ProgressView().controlSize(.small) }
                }
                if !input.isEmpty && normalizedHex(input) == nil {
                    Text("Format: #rrggbb, z. B. #42a5f5").font(.caption).foregroundStyle(.red)
                }
                if let error {
                    Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                if let note {
                    Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(width: 240)
            .onAppear {
                input = source == nil ? hex ?? "" : shown.hexString
                error = nil
            }
        }
    }

    /// Farbe übernehmen: lokal in `hex` oder über `saveCustom`.
    private func apply(_ color: String) {
        input = color
        guard let saveCustom else {
            hex = color
            return
        }
        saving = true
        error = nil
        Task {
            do {
                try await saveCustom(color)
                hex = nil
            } catch {
                self.error = "Speichern in Solidtime fehlgeschlagen: \(error.localizedDescription)"
            }
            saving = false
        }
    }
}

/// Icon-Feld; Klick öffnet die durchsuchbare MDI-Bibliothek.
/// `name == nil` heißt: `inherited` übernehmen.
private struct IconPickerButton: View {
    @Binding var name: String?
    let inherited: String
    /// nil = kein „übernehmen“-Eintrag; der Standard-Kreis wird dann nicht gespeichert
    let inheritLabel: String?
    let color: Color
    @State private var open = false
    @State private var query = ""

    private var filtered: [String] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: " ", with: "-")
        return q.isEmpty ? MDI.names : MDI.names.filter { $0.contains(q) }
    }

    var body: some View {
        let selected = name ?? inherited
        Button { open.toggle() } label: {
            MDIIcon(name: selected, size: 15)
                .foregroundStyle(color)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.07)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Icon: \(selected)")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Icon suchen, z. B. rocket", text: $query)
                    .textFieldStyle(.roundedBorder)
                if let inheritLabel {
                    Button {
                        name = nil
                        open = false
                    } label: {
                        HStack(spacing: 8) {
                            MDIIcon(name: inherited, size: 16).foregroundStyle(color)
                            Text(inheritLabel)
                            Spacer()
                            if name == nil { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
                let icons = filtered
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 2), count: 9), spacing: 2) {
                        ForEach(icons, id: \.self) { icon in
                            Button {
                                // Kunden: Standard-Kreis nicht speichern
                                name = inheritLabel == nil && icon == MDI.fallback ? nil : icon
                                open = false
                            } label: {
                                MDIIcon(name: icon, size: 20)
                                    .foregroundStyle(icon == name ? Color.white : Color.primary)
                                    .frame(width: 30, height: 30)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(icon == name ? Color.accentColor : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(icon)
                        }
                    }
                }
                .frame(height: 280)
                Text(icons.count == 1 ? "1 Icon" : "\(icons.count) Icons · Material Design Icons")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(width: 300)
        }
    }
}

/// Sortiert Kunden live um, sobald der gezogene Eintrag über einen anderen fährt.
private struct FavoriteDropDelegate: DropDelegate {
    let target: String
    let store: SettingsStore
    @Binding var dragging: String?

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target,
              let from = store.favoriteClients.firstIndex(of: dragging),
              let to = store.favoriteClients.firstIndex(of: target)
        else { return }
        withAnimation {
            store.favoriteClients.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

