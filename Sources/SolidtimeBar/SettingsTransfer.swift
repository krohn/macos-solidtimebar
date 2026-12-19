import Foundation

/// Einstellungen als JSON-Datei sichern und auf diesem oder einem anderen Mac
/// wieder einlesen. Enthält alle Werte aus `SettingsStore.transferKeys`, keine
/// Zugangsdaten (URL, Organisation, Token).
@MainActor
enum SettingsTransfer {
    /// Kennung im Dateikopf, damit fremde JSON-Dateien abgewiesen werden
    static let format = "SolidtimeBar-Einstellungen"
    static let version = 1

    /// Erwarteter Werttyp je Schlüssel (so, wie `UserDefaults` ihn speichert)
    enum Kind {
        case bool, int, number, strings, ints, stringMap, numberMap, intListMap

        func accepts(_ value: Any) -> Bool {
            switch self {
            // Wahrheitswerte und Zahlen sind in JSON beide NSNumber: Typ genau prüfen
            case .bool: (value as? NSNumber).map(Self.isBool) ?? false
            case .int: (value as? NSNumber).map { !Self.isBool($0) && $0.doubleValue == $0.doubleValue.rounded() } ?? false
            case .number: (value as? NSNumber).map { !Self.isBool($0) } ?? false
            case .strings: value is [String]
            case .ints: (value as? [Any])?.allSatisfy(Kind.int.accepts) ?? false
            case .stringMap: value is [String: String]
            case .numberMap: (value as? [String: Any])?.values.allSatisfy(Kind.number.accepts) ?? false
            case .intListMap: (value as? [String: Any])?.values.allSatisfy(Kind.ints.accepts) ?? false
            }
        }

        private static func isBool(_ n: NSNumber) -> Bool {
            CFGetTypeID(n) == CFBooleanGetTypeID()
        }
    }

    struct ImportError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// JSON mit Kopf (Format, Version, App-Version, Zeitpunkt) und den gesetzten Werten.
    static func export(
        from defaults: UserDefaults = .standard, keys: [String: Kind] = SettingsStore.transferKeys, now: Date = Date()
    ) throws -> Data {
        var settings: [String: Any] = [:]
        for key in keys.keys {
            if let value = defaults.object(forKey: key) { settings[key] = value }
        }
        let file: [String: Any] = [
            "format": format, "version": version, "app": AppVersion.short ?? "dev",
            "exportedAt": formatISODate(now), "settings": settings,
        ]
        return try JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys])
    }

    /// Prüft eine Datei und liefert die übernehmbaren Werte. Unbekannte Schlüssel
    /// (z. B. aus neueren Versionen) fallen weg; ein falscher Typ bricht ab.
    static func validated(_ data: Data, keys: [String: Kind] = SettingsStore.transferKeys) throws -> [String: Any] {
        guard let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              file["format"] as? String == format
        else { throw ImportError(message: "Keine SolidtimeBar-Einstellungsdatei") }
        guard let v = file["version"] as? Int, v <= version else {
            throw ImportError(message: "Datei stammt aus einer neueren SolidtimeBar-Version")
        }
        guard let settings = file["settings"] as? [String: Any] else {
            throw ImportError(message: "Datei enthält keine Einstellungen")
        }
        var result: [String: Any] = [:]
        for (key, value) in settings {
            guard let kind = keys[key] else { continue }
            guard kind.accepts(value) else { throw ImportError(message: "Ungültiger Wert für „\(key)“") }
            result[key] = value
        }
        return result
    }

    /// Schreibt geprüfte Werte nach `UserDefaults`; fehlende Werte bleiben unverändert.
    /// Gibt die Zahl der übernommenen Werte zurück.
    @discardableResult
    static func apply(_ data: Data, to defaults: UserDefaults = .standard, keys: [String: Kind] = SettingsStore.transferKeys) throws -> Int {
        let values = try validated(data, keys: keys)
        for (key, value) in values { defaults.set(value, forKey: key) }
        return values.count
    }
}

extension SettingsStore {
    /// Datei einlesen und alle Einstellungen neu laden (Pill und Panels folgen über `onChange`).
    func importSettings(_ data: Data) throws -> Int {
        let count = try SettingsTransfer.apply(data)
        load()
        return count
    }
}
