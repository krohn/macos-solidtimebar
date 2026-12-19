import AppKit

/// Version aus der Info.plist; ohne Bundle (`swift run`) nil.
enum AppVersion {
    static var short: String? {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    /// „Version 2.0.0 (Build 26 · abc1234)“; ohne Bundle „Entwicklungs-Build“.
    static var text: String {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let short else { return "Entwicklungs-Build" }
        let details = [
            (info["CFBundleVersion"] as? String).map { "Build \($0)" },
            info["SolidtimeBarCommit"] as? String,
        ].compactMap { $0 }.joined(separator: " · ")
        return details.isEmpty ? "Version \(short)" : "Version \(short) (\(details))"
    }
}

/// Fragt das neueste GitHub-Release ab und meldet eine neuere Version einmal per
/// Notification. Installieren bleibt Handarbeit (Link zur Release-Seite).
@MainActor
final class UpdateChecker: ObservableObject {
    static let repoURL = URL(string: "https://github.com/krohn/macos-solidtimebar")!
    static let releasesURL = repoURL.appendingPathComponent("releases")
    private static let apiURL = URL(string: "https://api.github.com/repos/krohn/macos-solidtimebar/releases/latest")!
    private static let interval: Duration = .seconds(24 * 3600)
    /// zuletzt gemeldete Version: pro Version nur eine Notification
    private static let notifiedKey = "notifiedUpdateVersion"

    enum State: Equatable {
        case idle, checking, upToDate
        case available(version: String, url: URL)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lastChecked: Date?

    /// meldet eine neue Version (Version, Release-Seite)
    var onUpdate: ((String, URL) -> Void)?

    /// Automatisch prüfen (beim Start und alle 24 h); „Jetzt prüfen“ geht immer.
    /// Beim Einschalten wird sofort geprüft.
    var automatic = true {
        didSet { if automatic && !oldValue { Task { await check() } } }
    }

    /// Prüft sofort und danach alle 24 h, sofern `automatic`.
    func start() {
        Task {
            while !Task.isCancelled {
                if automatic { await check() }
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    func check() async {
        guard state != .checking else { return }
        state = .checking
        do {
            var request = URLRequest(url: Self.apiURL)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status != 404 else { throw CheckError("Noch kein Release veröffentlicht") }
            guard status == 200 else { throw CheckError("GitHub antwortet mit HTTP \(status)") }
            let release = try JSONDecoder().decode(Release.self, from: data)
            let latest = release.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            lastChecked = Date()
            if let current = AppVersion.short, Self.isNewer(latest, than: current) {
                state = .available(version: latest, url: release.htmlUrl)
                if UserDefaults.standard.string(forKey: Self.notifiedKey) != latest {
                    UserDefaults.standard.set(latest, forKey: Self.notifiedKey)
                    onUpdate?(latest, release.htmlUrl)
                }
            } else {
                state = .upToDate
            }
        } catch {
            lastChecked = Date()
            state = .failed((error as? CheckError)?.message ?? error.localizedDescription)
        }
    }

    /// Vergleich nach Zahlen je Stelle: „2.10.0“ > „2.9.1“, „2.1“ == „2.1.0“.
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            v.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        }
        let (x, y) = (parts(a), parts(b))
        for i in 0..<max(x.count, y.count) {
            let (l, r) = (i < x.count ? x[i] : 0, i < y.count ? y[i] : 0)
            if l != r { return l > r }
        }
        return false
    }

    private struct Release: Decodable {
        let tagName: String
        let htmlUrl: URL

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlUrl = "html_url"
        }
    }

    private struct CheckError: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }
}
