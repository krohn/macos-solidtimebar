import Foundation

// MARK: - Modelle

/// Codable: Server-Antworten (snake_case per Decoder) und lokaler Zwischenspeicher (Feldnamen).
struct TimeEntry: Codable, Sendable {
    let id: String
    let start: String
    let end: String?
    let duration: Int?
    let description: String?
    let projectId: String?
    let taskId: String?
    let memberId: String?
    let billable: Bool?
    let tags: [String]?

    var isRunning: Bool { end == nil || duration == nil }
    var startDate: Date? { parseISODate(start) }

    /// Dauer in Sekunden – abgeschlossen aus `duration`, laufend aus `start` bis `now`.
    func seconds(now: Date) -> Int {
        if !isRunning, let duration { return duration }
        guard let s = startDate else { return 0 }
        return max(Int(now.timeIntervalSince(s)), 0)
    }

    /// Gruppierungs-Schlüssel für „aktueller Task“: task_id, sonst project_id.
    var groupKey: String? { taskId ?? projectId }
}

struct Project: Codable, Sendable {
    let id: String
    let name: String
    /// Projektfarbe als `#rrggbb`
    let color: String?
    let clientId: String?
    // Solidtime liefert je nach Version is_archived (bool) oder archived_at
    let isArchived: Bool?
    let archivedAt: String?
    let isBillable: Bool?
    let billable: Bool?
    let isPublic: Bool?
    /// geschätzte Zeit in Sekunden; beim Ändern der Farbe unverändert zurückschicken
    let estimatedTime: Int?

    var archived: Bool { isArchived ?? (archivedAt != nil) }
    var isBillableProject: Bool { isBillable ?? billable ?? false }
}

private struct Client: Decodable {
    let id: String
    let name: String
}

private struct Membership: Decodable {
    struct Org: Decodable {
        let id: String
        let name: String?
    }
    let id: String
    let organization: Org?
    let organizationId: String?

    var orgId: String? { organization?.id ?? organizationId }
}

private struct Page<T: Decodable>: Decodable {
    struct Meta: Decodable {
        let lastPage: Int?
        /// nur bei Time-Entries (limit/offset statt page)
        let total: Int?
    }
    let data: [T]
    let meta: Meta?
}

/// Projekt samt Kundenname (für Gruppierung im Menü).
struct ProjectWithClient: Codable, Sendable {
    let project: Project
    let clientName: String
}

/// Auswertung des heutigen Tages.
struct TodaySummary: Sendable {
    let total: Int
    let running: TimeEntry?
    /// heute kumulierte Zeit des laufenden Tasks/Projekts
    let currentTask: Int
    /// heute getrackte Sekunden je Projekt-ID
    let byProject: [String: Int]
}

struct APIError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - Client

actor SolidtimeAPI {
    private static let timeout: TimeInterval = 10

    private let baseURL: String
    private let token: String
    private var orgId: String
    private var memberId: String?

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    init(connection: Connection) {
        baseURL = connection.url
        token = connection.token
        orgId = connection.orgId
    }

    /// Verbindungstest: Benutzer und Organisationen des Tokens.
    func testConnection() async throws -> ConnectionInfo {
        struct Me: Decodable {
            struct User: Decodable {
                let name: String
                let email: String
            }
            let data: User
        }
        let me = try decoder.decode(Me.self, from: try await request("GET", "/api/v1/users/me"))
        let memberships = try decoder.decode(
            Page<Membership>.self, from: try await request("GET", "/api/v1/users/me/memberships")
        ).data
        let orgs = memberships.compactMap { m in m.orgId.map { ($0, m.organization?.name ?? $0) } }
        return ConnectionInfo(userName: me.data.name, email: me.data.email, organizations: orgs)
    }

    // MARK: HTTP

    private func request(
        _ method: String, _ path: String, query: [String: String] = [:], body: [String: Any]? = nil
    ) async throws -> Data {
        guard var comps = URLComponents(string: baseURL + path) else {
            throw APIError(message: "Ungültige URL")
        }
        if !query.isEmpty {
            comps.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var req = URLRequest(url: comps.url!, timeoutInterval: Self.timeout)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            // JSONSerialization statt Encodable: Solidtime erwartet explizite nulls
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let hint = http.statusCode == 401 ? " – Token ungültig" : http.statusCode == 404 ? " – URL prüfen" : ""
            throw APIError(message: "HTTP \(http.statusCode)\(hint)")
        }
        return data
    }

    /// GET über alle Seiten der Laravel-Pagination hinweg (meta.last_page).
    private func getAll<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> [T] {
        var results: [T] = []
        var page = 1
        while true {
            var q = query
            q["page"] = String(page)
            let body = try decoder.decode(Page<T>.self, from: try await request("GET", path, query: q))
            results += body.data
            guard let last = body.meta?.lastPage, page < last else { break }
            page += 1
        }
        return results
    }

    // MARK: Organisation

    /// Ermittelt org_id und member_id (Membership-ID) und cached beide.
    private func resolveMembership() async throws -> (org: String, member: String) {
        if !orgId.isEmpty, let memberId { return (orgId, memberId) }
        let data = try await request("GET", "/api/v1/users/me/memberships")
        let memberships = try decoder.decode(Page<Membership>.self, from: data).data
        // passende Membership zur (evtl. per Env gesetzten) org_id wählen, sonst erste
        guard let m = memberships.first(where: { !orgId.isEmpty && $0.orgId == orgId }) ?? memberships.first,
              let org = m.orgId
        else { throw APIError(message: "Keine Organisation gefunden") }
        orgId = org
        memberId = m.id
        return (org, m.id)
    }

    // MARK: Time-Entries

    /// Time-Entries des eigenen Members im Zeitraum. Der Endpunkt ignoriert `page`
    /// und blättert per limit/offset (meta.total), daher eigene Schleife.
    private func fetchEntries(from start: Date, to end: Date) async throws -> [TimeEntry] {
        let (org, member) = try await resolveMembership()
        let limit = 500
        var results: [TimeEntry] = []
        while true {
            let query = [
                "start": formatISODate(start), "end": formatISODate(end), "member_id": member,
                "limit": String(limit), "offset": String(results.count),
            ]
            let data = try await request("GET", "/api/v1/organizations/\(org)/time-entries", query: query)
            let body = try decoder.decode(Page<TimeEntry>.self, from: data)
            results += body.data
            guard body.data.count == limit, results.count < body.meta?.total ?? 0 else { break }
        }
        return results
    }

    func fetchToday() async throws -> TodaySummary {
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        return summarizeToday(try await fetchEntries(from: start, to: end), now: Date())
    }

    /// Einträge der ISO-Woche von `date` (Montag 00:00 bis Sonntag 24:00).
    func fetchWeekEntries(containing date: Date) async throws -> [TimeEntry] {
        let start = isoWeekStart(date)
        return try await fetchEntries(from: start, to: isoCalendar.date(byAdding: .day, value: 7, to: start)!)
    }

    /// Sekunden je Tag und Projekt in der ISO-Woche von `date`.
    func fetchWeek(containing date: Date) async throws -> WeekDays {
        groupByDay(try await fetchWeekEntries(containing: date), now: Date())
    }

    // MARK: Projekte

    /// Alle Projekte samt archivierten (die braucht die Historie für Namen und Farben),
    /// sortiert nach Kunde (ohne Kunde ans Ende), dann alphabetisch.
    func fetchProjects() async throws -> [ProjectWithClient] {
        let org = try await resolveMembership().org
        let clients: [Client] = try await getAll("/api/v1/organizations/\(org)/clients")
        let clientNames = Dictionary(clients.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let projects: [Project] = try await getAll("/api/v1/organizations/\(org)/projects")
        return projects
            .map { ProjectWithClient(project: $0, clientName: $0.clientId.flatMap { clientNames[$0] } ?? "") }
            .sorted {
                ($0.clientName.isEmpty ? 1 : 0, $0.clientName.lowercased(), $0.project.name.lowercased())
                    < ($1.clientName.isEmpty ? 1 : 0, $1.clientName.lowercased(), $1.project.name.lowercased())
            }
    }

    /// Projektfarbe in Solidtime ändern. Die API verlangt beim PUT auch Name,
    /// Abrechenbarkeit und Kunde; die übrigen Felder gehen unverändert zurück,
    /// `billable_rate` fehlt absichtlich (dann bleibt der Satz erhalten).
    func updateProjectColor(_ project: Project, color: String) async throws {
        let org = try await resolveMembership().org
        var payload: [String: Any] = [
            "name": project.name,
            "color": color,
            "is_billable": project.isBillableProject,
            "client_id": project.clientId ?? NSNull(),
            "is_archived": project.archived,
            "estimated_time": project.estimatedTime ?? NSNull(),
        ]
        if let isPublic = project.isPublic { payload["is_public"] = isPublic }
        _ = try await request("PUT", "/api/v1/organizations/\(org)/projects/\(project.id)", body: payload)
    }

    /// Startet einen Timer im Projekt; `at` erlaubt nachgesendete Starts (Offline-Modus).
    func startEntry(_ project: Project, at: Date = Date()) async throws {
        let (org, member) = try await resolveMembership()
        let payload: [String: Any] = [
            "member_id": member,
            "start": formatISODate(at),
            "end": NSNull(),
            "billable": project.isBillableProject,
            "project_id": project.id,
            "task_id": NSNull(),
            "description": project.name,
            "tags": [String](),
        ]
        _ = try await request("POST", "/api/v1/organizations/\(org)/time-entries", body: payload)
    }

    private func stopEntry(_ entry: TimeEntry, at: Date = Date()) async throws {
        let (org, member) = try await resolveMembership()
        // nie vor dem Start beenden (nachgesendeter Stopp, Timer anderswo später gestartet)
        let end = max(at, entry.startDate ?? at)
        let payload: [String: Any] = [
            "member_id": entry.memberId ?? member,
            "start": entry.start,
            "end": formatISODate(end),
            "billable": entry.billable ?? false,
            "project_id": entry.projectId ?? NSNull(),
            "task_id": entry.taskId ?? NSNull(),
            "description": entry.description ?? NSNull(),
            "tags": entry.tags ?? [],
        ]
        _ = try await request("PUT", "/api/v1/organizations/\(org)/time-entries/\(entry.id)", body: payload)
    }

    /// Wechselt den laufenden Timer auf `project`. Ein bereits laufendes (gleiches)
    /// Projekt wird gestoppt (Toggle), ein anderes ausgetauscht.
    func switchTo(_ project: Project) async throws {
        // frischen Serverstand holen statt dem Cache zu vertrauen
        // (Timer könnte extern gestoppt/gewechselt sein)
        let active = try await fetchToday().running
        // Laufenden Timer immer zuerst stoppen (Solidtime erlaubt nur einen offenen
        // Timer); scheitert danach startEntry, bleibt kein Timer laufen.
        if let active { try await stopEntry(active) }
        if active?.projectId != project.id { try await startEntry(project) }
    }

    /// Stoppt den laufenden Timer (falls einer läuft), bei nachgesendeten Stopps zum Zeitpunkt `at`.
    func stopRunning(at: Date = Date()) async throws {
        if let active = try await fetchToday().running { try await stopEntry(active, at: at) }
    }
}

// MARK: - Datum

nonisolated(unsafe) private let isoFormatter: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
}()

nonisolated(unsafe) private let isoFractionalFormatter: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()

/// UTC im Format `2026-01-31T08:00:00Z`, wie es die Solidtime-API erwartet.
func formatISODate(_ date: Date) -> String { isoFormatter.string(from: date) }

func parseISODate(_ s: String) -> Date? {
    isoFormatter.date(from: s) ?? isoFractionalFormatter.date(from: s)
}

/// Sekunden je Tag (Tagesbeginn) und Projekt-ID ("" = ohne Projekt)
typealias WeekDays = [Date: [String: Int]]

/// Auswertung von heute aus Einträgen; ein Eintrag zählt zum Tag seines Starts.
func summarizeToday(_ entries: [TimeEntry], now: Date) -> TodaySummary {
    let today = Calendar.current.startOfDay(for: now)
    var total = 0
    var running: TimeEntry?
    var byKey: [String: Int] = [:]
    var byProject: [String: Int] = [:]
    for e in entries where e.startDate.map({ Calendar.current.startOfDay(for: $0) == today }) ?? false {
        let dur = e.seconds(now: now)
        total += dur
        byKey[e.groupKey ?? "", default: 0] += dur
        if let pid = e.projectId { byProject[pid, default: 0] += dur }
        if e.isRunning { running = e }
    }
    let currentTask = running.map { byKey[$0.groupKey ?? ""] ?? 0 } ?? 0
    return TodaySummary(total: total, running: running, currentTask: currentTask, byProject: byProject)
}

/// Sekunden je Tag (Tag des Starts) und Projekt-ID.
func groupByDay(_ entries: [TimeEntry], now: Date) -> WeekDays {
    var days: WeekDays = [:]
    for e in entries {
        guard let start = e.startDate else { continue }
        days[isoCalendar.startOfDay(for: start), default: [:]][e.projectId ?? "", default: 0] += e.seconds(now: now)
    }
    return days
}

/// Kalender mit Wochenbeginn Montag in der lokalen Zeitzone
let isoCalendar: Calendar = {
    var cal = Calendar(identifier: .iso8601)
    cal.timeZone = .current
    return cal
}()

func isoWeekStart(_ date: Date) -> Date {
    isoCalendar.dateInterval(of: .weekOfYear, for: date)!.start
}
