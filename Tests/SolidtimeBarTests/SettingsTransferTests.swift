import Foundation
import Testing

@testable import SolidtimeBar

@MainActor @Suite struct SettingsTransferTests {
    /// eigene UserDefaults-Domäne je Test, damit nichts Echtes überschrieben wird
    private func suite(_ name: String) -> UserDefaults {
        let d = UserDefaults(suiteName: "SolidtimeBarTests.\(name)")!
        d.removePersistentDomain(forName: "SolidtimeBarTests.\(name)")
        return d
    }

    private func file(_ settings: [String: Any], format: String = SettingsTransfer.format, version: Int = 1) -> Data {
        try! JSONSerialization.data(withJSONObject: ["format": format, "version": version, "settings": settings])
    }

    @Test func hinUndZurueck() throws {
        let a = suite("a"), b = suite("b")
        a.set(["k1", "k2"], forKey: "favoriteClientIds")
        a.set(["k1": "AB"], forKey: "clientAbbreviations")
        a.set(4, forKey: "workDays")
        a.set(37.5, forKey: "weeklyHours")
        a.set(true, forKey: "workTimePerWeekday")
        a.set(["2": 7.5, "6": 8.0], forKey: "weekdayHours")
        a.set(["2": [480, 1080]], forKey: "reminderDays")
        a.set([23400, 28800], forKey: "warningSeconds")
        a.set("geheim", forKey: "solidtimeURL")  // Zugangsdaten gehören nicht dazu

        let data = try SettingsTransfer.export(from: a)
        #expect(!String(decoding: data, as: UTF8.self).contains("geheim"))
        #expect(try SettingsTransfer.apply(data, to: b) == 8)

        #expect(b.stringArray(forKey: "favoriteClientIds") == ["k1", "k2"])
        #expect(b.dictionary(forKey: "clientAbbreviations") as? [String: String] == ["k1": "AB"])
        #expect(b.object(forKey: "workDays") as? Int == 4)
        #expect(b.object(forKey: "weeklyHours") as? Double == 37.5)
        #expect(b.bool(forKey: "workTimePerWeekday"))
        #expect(b.dictionary(forKey: "weekdayHours") as? [String: Double] == ["2": 7.5, "6": 8])
        #expect(b.dictionary(forKey: "reminderDays") as? [String: [Int]] == ["2": [480, 1080]])
        #expect(b.array(forKey: "warningSeconds") as? [Int] == [23400, 28800])
        #expect(b.object(forKey: "solidtimeURL") == nil)
    }

    @Test func fremdeDateiAbgewiesen() {
        #expect(throws: SettingsTransfer.ImportError.self) { try SettingsTransfer.validated(Data("{}".utf8)) }
        #expect(throws: SettingsTransfer.ImportError.self) { try SettingsTransfer.validated(Data("kein json".utf8)) }
        #expect(throws: SettingsTransfer.ImportError.self) { try SettingsTransfer.validated(file([:], format: "anderes")) }
        #expect(throws: SettingsTransfer.ImportError.self) { try SettingsTransfer.validated(file([:], version: 99)) }
    }

    @Test func falscheTypenAbgewiesen() {
        for bad: [String: Any] in [
            ["workDays": "5"], ["workDays": 4.5], ["workDays": true],
            ["chartColorByClient": 1], ["warningSeconds": [1.5]],
            ["clientIcons": ["k": 3]], ["weekdayHours": ["2": "acht"]], ["reminderDays": ["2": [8, "x"]]],
        ] {
            #expect(throws: SettingsTransfer.ImportError.self, "\(bad)") { try SettingsTransfer.validated(file(bad)) }
        }
    }

    @Test func unbekannteSchluesselIgnoriert() throws {
        let values = try SettingsTransfer.validated(file(["neuInSpaeterVersion": 1, "workDays": 3]))
        #expect(values.keys.sorted() == ["workDays"])
    }

    /// Import über den Store: Werte landen sofort in den Eigenschaften
    @Test func importLaedtStore() throws {
        let keys = Array(SettingsStore.transferKeys.keys)
        let before = Dictionary(uniqueKeysWithValues: keys.compactMap { k in UserDefaults.standard.object(forKey: k).map { (k, $0) } })
        defer {
            keys.forEach(UserDefaults.standard.removeObject(forKey:))
            before.forEach { UserDefaults.standard.set($0.value, forKey: $0.key) }
        }
        let store = SettingsStore()
        let count = try store.importSettings(file([
            "workDays": 4, "weekdayHours": ["2": 7.5], "warningSeconds": [28800, 23400], "meetingLeadMinutes": 3,
        ]))
        #expect(count == 4)
        #expect(store.workDays == 4)
        #expect(store.weekdayHours == [2: 7.5])
        #expect(store.warnings == [23400, 28800], "beim Laden sortiert")
        #expect(store.meetingLeadMinutes == 3)
    }
}
