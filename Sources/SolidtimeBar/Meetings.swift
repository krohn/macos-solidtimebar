import EventKit
import Foundation

/// Termine aus dem macOS-Kalender (EventKit): Zugriff anfragen, Kalender auflisten
/// und Meetings finden, zu deren Beginn nachgefragt werden soll.
@MainActor
final class MeetingWatcher: ObservableObject {
    struct CalendarInfo: Identifiable, Hashable {
        let id: String
        let title: String
        let source: String
        let color: CGColor?
    }

    struct Meeting: Equatable {
        /// eindeutig je Vorkommen (Serientermine teilen sich die `eventIdentifier`)
        let key: String
        let title: String
        let start: Date
    }

    private let store = EKEventStore()
    @Published private(set) var authorized = false
    @Published private(set) var denied = false
    @Published private(set) var calendars: [CalendarInfo] = []
    /// bereits gemeldete Meetings (`Meeting.key`)
    private var fired = Set<String>()

    init() {
        updateStatus()
        // Kalender hinzugefügt/geändert (auch in Kalender.app): Liste neu lesen
        NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.loadCalendars() }
        }
    }

    private func updateStatus() {
        let status = EKEventStore.authorizationStatus(for: .event)
        authorized = status == .fullAccess
        denied = status == .denied || status == .restricted
        loadCalendars()
    }

    /// Fragt einmalig nach Zugriff (Systemdialog); danach nur noch Systemeinstellungen.
    func requestAccess() async {
        _ = try? await store.requestFullAccessToEvents()
        updateStatus()
    }

    private func loadCalendars() {
        guard authorized else { return calendars = [] }
        calendars = store.calendars(for: .event)
            .map { CalendarInfo(id: $0.calendarIdentifier, title: $0.title, source: $0.source.title, color: $0.cgColor) }
            .sorted { ($0.source, $0.title) < ($1.source, $1.title) }
    }

    /// Meetings, deren Nachfrage jetzt fällig ist: Beginn in höchstens `lead` Sekunden
    /// und nicht länger als 5 Min her (z. B. nach dem Aufwachen). Jedes nur einmal.
    func due(now: Date, lead: TimeInterval, excluded: Set<String>) -> [Meeting] {
        guard authorized else { return [] }
        let cals = store.calendars(for: .event).filter { !excluded.contains($0.calendarIdentifier) }
        guard !cals.isEmpty else { return [] }
        let predicate = store.predicateForEvents(
            withStart: now.addingTimeInterval(-300), end: now.addingTimeInterval(lead + 1), calendars: cals
        )
        let meetings = store.events(matching: predicate)
            .filter { isMeeting($0) && $0.startDate.timeIntervalSince(now) <= lead && $0.startDate >= now.addingTimeInterval(-300) }
            .map { Meeting(key: "\($0.calendarItemIdentifier)|\($0.startDate.timeIntervalSince1970)", title: $0.title ?? "Termin", start: $0.startDate) }
            .filter { !fired.contains($0.key) }
            .sorted { $0.start < $1.start }
        fired.formUnion(meetings.map(\.key))
        return meetings
    }

    /// Ganztägige, abgesagte und selbst abgelehnte Termine zählen nicht.
    private func isMeeting(_ event: EKEvent) -> Bool {
        if event.isAllDay || event.status == .canceled { return false }
        let me = event.attendees?.first(where: \.isCurrentUser)
        return me?.participantStatus != .declined
    }
}
