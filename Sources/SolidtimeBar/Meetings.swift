import EventKit
import Foundation

/// Termine aus dem macOS-Kalender (EventKit): Zugriff anfragen, Kalender auflisten
/// und Meetings finden, zu deren Beginn oder Ende jetzt nachgefragt werden soll.
@MainActor
final class MeetingWatcher: ObservableObject {
    struct CalendarInfo: Identifiable, Hashable {
        let id: String
        let title: String
        let source: String
        let color: CGColor?
    }

    /// Zeitpunkt der Nachfrage relativ zum Meeting
    enum Moment: String, CaseIterable {
        /// `offset` Sekunden vor Beginn
        case start
        /// `offset` Sekunden vor Ende
        case beforeEnd
        /// `offset` Sekunden nach Ende
        case afterEnd
    }

    struct Meeting: Equatable {
        /// eindeutig je Vorkommen (Serientermine teilen sich die `eventIdentifier`)
        let key: String
        let title: String
        let start: Date
        let end: Date
    }

    private let store = EKEventStore()
    @Published private(set) var authorized = false
    @Published private(set) var denied = false
    @Published private(set) var calendars: [CalendarInfo] = []
    /// bereits gemeldete Meetings (`Meeting.key` → Ende); ältere als ein Tag fallen raus
    private var fired: [String: Date] = [:]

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

    /// Meetings, deren Nachfrage zu `moment` jetzt fällig ist: Auslösezeit erreicht
    /// und nicht länger als 5 Min her (z. B. nach dem Aufwachen). Je Moment nur einmal.
    func due(now: Date, moment: Moment, offset: TimeInterval, excluded: Set<String>) -> [Meeting] {
        guard authorized else { return [] }
        let cals = store.calendars(for: .event).filter { !excluded.contains($0.calendarIdentifier) }
        guard !cals.isEmpty else { return [] }
        // Suchfenster großzügig: liefert alle Termine, die es überlappen (auch lange)
        let predicate = store.predicateForEvents(
            withStart: now.addingTimeInterval(-300 - offset), end: now.addingTimeInterval(offset + 1), calendars: cals
        )
        let meetings = store.events(matching: predicate)
            .filter(isMeeting)
            .filter { Self.isDue(moment: moment, start: $0.startDate, end: $0.endDate, offset: offset, now: now) }
            .map {
                Meeting(
                    key: "\(moment.rawValue)|\($0.calendarItemIdentifier)|\($0.startDate.timeIntervalSince1970)",
                    title: $0.title ?? "Termin", start: $0.startDate, end: $0.endDate
                )
            }
            .filter { fired[$0.key] == nil }
            .sorted { $0.start < $1.start }
        fired = fired.filter { $0.value > now.addingTimeInterval(-86400) }
        for m in meetings { fired[m.key] = m.end }
        return meetings
    }

    /// Auslösezeit erreicht und höchstens 5 Min her.
    nonisolated static func isDue(moment: Moment, start: Date, end: Date, offset: TimeInterval, now: Date) -> Bool {
        let trigger = switch moment {
        case .start: start.addingTimeInterval(-offset)
        case .beforeEnd: end.addingTimeInterval(-offset)
        case .afterEnd: end.addingTimeInterval(offset)
        }
        return trigger <= now && trigger >= now.addingTimeInterval(-300)
    }

    /// Ganztägige, abgesagte und selbst abgelehnte Termine zählen nicht.
    private func isMeeting(_ event: EKEvent) -> Bool {
        if event.isAllDay || event.status == .canceled { return false }
        let me = event.attendees?.first(where: \.isCurrentUser)
        return me?.participantStatus != .declined
    }
}
