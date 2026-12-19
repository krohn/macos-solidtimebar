import Foundation

/// Start oder Stopp, der offline lokal ausgeführt wurde und noch an Solidtime geht.
enum PendingAction: Codable, Sendable, Equatable {
    case start(projectId: String, at: Date)
    case stop(at: Date)
}

/// Letzter Stand vom Server plus offline ausgeführte Aktionen; liegt als JSON in
/// `~/Library/Application Support/SolidtimeBar/cache.json`, damit die App auch nach
/// einem Neustart ohne Verbindung den letzten Stand zeigt.
struct OfflineCache: Codable, Sendable {
    /// `Connection.cacheKey`: Daten einer anderen Instanz werden verworfen
    var key: String
    var projects: [ProjectWithClient] = []
    /// Einträge der laufenden Woche, offline ergänzt um lokale (`local-…`)
    var entries: [TimeEntry] = []
    /// letzter erfolgreicher Abruf
    var fetchedAt: Date?
    var pending: [PendingAction] = []

    /// ID-Präfix offline angelegter Einträge (noch nicht bei Solidtime)
    static let localPrefix = "local-"

    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SolidtimeBar", isDirectory: true)
        return dir.appendingPathComponent("cache.json")
    }

    /// Zwischenspeicher zu `key`; fehlt er oder gehört er zu einer anderen Instanz, ein leerer.
    static func load(key: String) -> OfflineCache {
        guard let data = try? Data(contentsOf: fileURL),
              let cache = try? JSONDecoder().decode(OfflineCache.self, from: data),
              cache.key == key
        else { return OfflineCache(key: key) }
        return cache
    }

    func save() {
        let url = Self.fileURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(self) { try? data.write(to: url, options: .atomic) }
    }

    /// Nur die Einträge der laufenden ISO-Woche (offline über den Wochenwechsel hinweg).
    func weekEntries(now: Date) -> [TimeEntry] {
        let start = isoWeekStart(now)
        return entries.filter { e in e.startDate.map { $0 >= start } ?? false }
    }

    // MARK: Lokale Aktionen

    /// Timer offline umschalten wie `SolidtimeAPI.switchTo`: laufenden stoppen,
    /// bei einem anderen Projekt (bzw. ohne laufenden) neuen starten.
    mutating func switchTo(projectId: String, name: String, at now: Date) {
        let running = entries.first(where: \.isRunning)
        if running != nil { stopRunning(at: now) }
        guard running?.projectId != projectId else { return }
        entries.append(TimeEntry(
            id: Self.localPrefix + UUID().uuidString, start: formatISODate(now), end: nil, duration: nil,
            description: name, projectId: projectId, taskId: nil, memberId: nil, billable: nil, tags: nil
        ))
        pending.append(.start(projectId: projectId, at: now))
    }

    /// Laufenden Timer offline stoppen (falls einer läuft).
    mutating func stopRunning(at now: Date) {
        guard let i = entries.firstIndex(where: \.isRunning) else { return }
        let e = entries[i]
        let start = e.startDate ?? now
        entries[i] = TimeEntry(
            id: e.id, start: e.start, end: formatISODate(max(now, start)),
            duration: max(Int(now.timeIntervalSince(start)), 0), description: e.description,
            projectId: e.projectId, taskId: e.taskId, memberId: e.memberId, billable: e.billable, tags: e.tags
        )
        pending.append(.stop(at: now))
    }
}

/// Netzwerkfehler (Server nicht erreichbar, kein Netz, Zeitüberschreitung) – im
/// Gegensatz zu HTTP-Fehlern wie 401 oder einem ungültigen Zertifikat, die sichtbar
/// gemeldet werden statt still Aktionen einzureihen.
func isOfflineError(_ error: Error) -> Bool {
    guard let error = error as? URLError else { return false }
    let network: Set<URLError.Code> = [
        .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost,
        .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed, .callIsActive,
    ]
    return network.contains(error.code)
}

extension TimeEntry {
    /// offline angelegt, noch nicht an Solidtime übertragen
    var isLocal: Bool { id.hasPrefix(OfflineCache.localPrefix) }
}
