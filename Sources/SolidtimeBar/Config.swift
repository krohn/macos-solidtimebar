import Foundation

/// Zugangsdaten zur Solidtime-Instanz (aus Umgebung bzw. `.env`).
struct Config: Sendable {
    let url: String
    let token: String
    let orgId: String

    var isComplete: Bool { !url.isEmpty && !token.isEmpty }

    /// Lädt die Konfiguration – im Repo-Betrieb wie im gebauten `.app`-Bundle.
    ///
    /// Suchreihenfolge für die `.env` (erste existierende Datei gewinnt):
    ///   1. `$SOLIDTIMEBAR_ENV` – expliziter Pfad
    ///   2. `~/.config/solidtimebar/.env` – überschreibt die im Bundle eingebettete
    ///      `.env` (Token ändern ohne Neu-Bauen)
    ///   3. `.env` in den Bundle-Resources
    ///   4. `.env` im Arbeitsverzeichnis (Entwicklung)
    /// Bereits gesetzte Umgebungsvariablen haben Vorrang vor der Datei.
    static func load() -> Config {
        let env = ProcessInfo.processInfo.environment
        var candidates: [String] = []
        if let override = env["SOLIDTIMEBAR_ENV"], !override.isEmpty {
            candidates.append(override)
        }
        candidates.append(NSHomeDirectory() + "/.config/solidtimebar/.env")
        if let bundled = Bundle.main.path(forResource: ".env", ofType: nil) {
            candidates.append(bundled)
        }
        candidates.append(FileManager.default.currentDirectoryPath + "/.env")

        var values: [String: String] = [:]
        if let path = candidates.first(where: { FileManager.default.isReadableFile(atPath: $0) }) {
            values = parseDotenv(path)
        }
        for key in ["SOLIDTIME_URL", "SOLIDTIME_TOKEN", "SOLIDTIME_ORG_ID"] {
            if let v = env[key] { values[key] = v }
        }

        var url = values["SOLIDTIME_URL"] ?? ""
        while url.hasSuffix("/") { url.removeLast() }
        return Config(
            url: url,
            token: values["SOLIDTIME_TOKEN"] ?? "",
            orgId: values["SOLIDTIME_ORG_ID"] ?? ""
        )
    }

    /// Minimaler `.env`-Parser: `KEY=VALUE`, `#`-Kommentare, optionale Quotes.
    private static func parseDotenv(_ path: String) -> [String: String] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [:] }
        var result: [String: String] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("export ") { line.removeFirst("export ".count) }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let q = value.first, q == "\"" || q == "'", value.last == q {
                value = String(value.dropFirst().dropLast())
            }
            result[key] = value
        }
        return result
    }
}
