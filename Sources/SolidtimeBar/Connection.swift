import Foundation
import Security

/// Zugangsdaten zur Solidtime-Instanz: URL und Organisation in `UserDefaults`,
/// das API-Token im macOS-Schlüsselbund.
struct Connection: Sendable, Equatable {
    private static let urlKey = "solidtimeURL"
    private static let orgKey = "solidtimeOrgId"

    var url: String
    var token: String
    /// leer = erste Organisation des Kontos
    var orgId: String

    var isComplete: Bool { !url.isEmpty && !token.isEmpty }

    /// Instanz und Organisation: Wechselt er, gilt der lokale Zwischenspeicher nicht mehr.
    var cacheKey: String { url + "|" + orgId }

    static func load() -> Connection {
        let d = UserDefaults.standard
        let url = d.string(forKey: urlKey) ?? ""
        return Connection(url: url, token: url.isEmpty ? "" : Keychain.read(account: url) ?? "", orgId: d.string(forKey: orgKey) ?? "")
    }

    /// Speichert die Werte; ein Token zu einer früheren URL wird entfernt.
    /// Wirft, wenn der Schlüsselbund das Token nicht annimmt (z. B. Zugriff abgelehnt);
    /// dann bleibt alles beim Alten.
    func save(replacing old: Connection) throws {
        if token.isEmpty { Keychain.delete(account: url) } else { try Keychain.write(token, account: url) }
        if !old.url.isEmpty, old.url != url { Keychain.delete(account: old.url) }
        let d = UserDefaults.standard
        d.set(url, forKey: Self.urlKey)
        d.set(orgId, forKey: Self.orgKey)
    }

    /// „time.example.com/“ → „https://time.example.com“; leer bleibt leer.
    static func normalizedURL(_ input: String) -> String {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") { s = "https://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// Unverschlüsseltes `http://` zu einem anderen Rechner: Das Token ginge im Klartext übers Netz.
    /// Erlaubt bleibt `http://` nur für diesen Mac (localhost, 127.0.0.1, ::1).
    static func isInsecure(_ url: String) -> Bool {
        guard let comps = URLComponents(string: url), comps.scheme?.lowercased() == "http" else { return false }
        return !["localhost", "127.0.0.1", "::1", "[::1]"].contains(comps.host?.lowercased() ?? "")
    }
}

/// Generisches Passwort im Anmelde-Schlüsselbund (Dienst „SolidtimeBar“, Konto = Instanz-URL).
enum Keychain {
    private static let service = "SolidtimeBar"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func read(account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, account: String) throws {
        let data = Data(value.utf8)
        var status = SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query(account)
            q[kSecValueData as String] = data
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            let reason = SecCopyErrorMessageString(status, nil) as String? ?? "Fehler \(status)"
            throw APIError(message: "Schlüsselbund: \(reason)")
        }
    }

    static func delete(account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}

/// Ergebnis des Verbindungstests
struct ConnectionInfo: Sendable {
    let userName: String
    let email: String
    let organizations: [(id: String, name: String)]
}

/// Eingaben im Tab „Solidtime“: Entwurf, Verbindungstest und Übernahme.
@MainActor
final class ConnectionModel: ObservableObject {
    struct Organization: Hashable {
        let id: String
        let name: String
    }

    enum TestState: Equatable {
        case idle, testing
        case ok(String)
        case failed(String)
    }

    @Published var url: String { didSet { invalidate() } }
    @Published var token: String { didSet { invalidate() } }
    @Published var orgId: String
    @Published private(set) var organizations: [Organization] = []
    @Published private(set) var state: TestState = .idle
    @Published private(set) var saved: Connection
    /// zuletzt erfolgreich getesteter Entwurf (URL + Token)
    private var tested: (url: String, token: String)?

    /// offline gemerkte Aktionen (Rückfrage, bevor die Instanz wechselt)
    let pendingCount: () -> Int
    private let apply: (Connection) throws -> Void

    init(saved: Connection, pendingCount: @escaping () -> Int, apply: @escaping (Connection) throws -> Void) {
        self.saved = saved
        url = saved.url
        token = saved.token
        orgId = saved.orgId
        self.pendingCount = pendingCount
        self.apply = apply
    }

    var draft: Connection {
        Connection(
            url: Connection.normalizedURL(url), token: token.trimmingCharacters(in: .whitespacesAndNewlines),
            orgId: orgId
        )
    }

    var canSave: Bool {
        guard case .ok = state, let tested else { return false }
        return tested == (draft.url, draft.token) && draft != saved
    }

    /// Speichern wechselt Instanz bzw. Organisation (Zwischenspeicher wird verworfen)
    var changesInstance: Bool { saved.isComplete && draft.cacheKey != saved.cacheKey }

    private func invalidate() {
        if state != .testing { state = .idle }
    }

    func test() async {
        let candidate = draft
        guard !candidate.url.isEmpty, !candidate.token.isEmpty else {
            state = .failed("URL und Token eintragen")
            return
        }
        guard !Connection.isInsecure(candidate.url) else {
            state = .failed("Unverschlüsselt (http://) nur für localhost – bitte https:// verwenden")
            return
        }
        state = .testing
        do {
            let info = try await SolidtimeAPI(connection: candidate).testConnection()
            organizations = info.organizations.map { Organization(id: $0.id, name: $0.name) }
            if !organizations.contains(where: { $0.id == orgId }) { orgId = organizations.first?.id ?? "" }
            tested = (candidate.url, candidate.token)
            url = candidate.url
            state = .ok("Verbunden als \(info.userName) (\(info.email))")
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func save() {
        let new = draft
        do {
            try apply(new)
            saved = new
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}
