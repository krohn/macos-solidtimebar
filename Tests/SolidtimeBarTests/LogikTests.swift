import AppKit
import Foundation
import Testing

@testable import SolidtimeBar

// MARK: - Hilfen

/// Fester Kalender (UTC), damit Wochentag und Uhrzeit nicht von der Maschine abhängen
private let utc: Calendar = {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    return cal
}()

private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0, calendar: Calendar = utc) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
}

private func entry(
    _ id: String, project: String?, start: Date, seconds: Int? = nil
) -> TimeEntry {
    TimeEntry(
        id: id, start: formatISODate(start), end: seconds.map { formatISODate(start.addingTimeInterval(TimeInterval($0))) },
        duration: seconds, description: nil, projectId: project, taskId: nil, memberId: nil, billable: nil, tags: nil
    )
}

// MARK: - Meetings

@Suite struct MeetingDueTests {
    // Meeting 10:00–11:00, Abstand 5 Min; Nachfrage höchstens 5 Min nach der Auslösezeit
    let start = date(21, 10), end = date(21, 11), offset: TimeInterval = 300

    func due(_ moment: MeetingWatcher.Moment, _ now: Date) -> Bool {
        MeetingWatcher.isDue(moment: moment, start: start, end: end, offset: offset, now: now)
    }

    @Test func beginn() {
        #expect(!due(.start, date(21, 9, 54, 59)))
        #expect(due(.start, date(21, 9, 55)))
        #expect(due(.start, date(21, 10)))
        #expect(!due(.start, date(21, 10, 0, 1)))
    }

    @Test func vorEnde() {
        #expect(!due(.beforeEnd, date(21, 10, 54, 59)))
        #expect(due(.beforeEnd, date(21, 10, 55)))
        #expect(!due(.beforeEnd, date(21, 11, 0, 1)))
    }

    @Test func nachEnde() {
        #expect(!due(.afterEnd, date(21, 11, 4, 59)))
        #expect(due(.afterEnd, date(21, 11, 5)))
        #expect(due(.afterEnd, date(21, 11, 10)))
        #expect(!due(.afterEnd, date(21, 11, 10, 1)))
    }
}

// MARK: - Zeitfenster der Nachfragen

@Suite struct ReminderWindowTests {
    // 21.12.2026 = Montag (2), 25.12. = Freitag (6), 26.12. = Samstag (7)
    @Test func tagesfenster() {
        let days = [2: DayWindow(start: 8 * 60, end: 18 * 60)]
        #expect(!reminderWindowContains(date(21, 7, 59), days: days, calendar: utc))
        #expect(reminderWindowContains(date(21, 8), days: days, calendar: utc))
        #expect(reminderWindowContains(date(21, 17, 59), days: days, calendar: utc))
        #expect(!reminderWindowContains(date(21, 18), days: days, calendar: utc), "Ende exklusiv")
        #expect(!reminderWindowContains(date(22, 9), days: days, calendar: utc), "Dienstag aus")
    }

    @Test func ueberMitternacht() {
        let days = [6: DayWindow(start: 22 * 60, end: 2 * 60)]
        #expect(!reminderWindowContains(date(25, 21, 59), days: days, calendar: utc))
        #expect(reminderWindowContains(date(25, 23), days: days, calendar: utc))
        #expect(reminderWindowContains(date(26, 1, 59), days: days, calendar: utc), "Rest am Samstag")
        #expect(!reminderWindowContains(date(26, 2), days: days, calendar: utc))
    }
}

// MARK: - Auswertung der Einträge

@Suite struct AuswertungTests {
    @Test func heute() {
        let cal = Calendar.current
        let now = date(21, 12, calendar: cal)
        let entries = [
            entry("1", project: "A", start: date(21, 9, calendar: cal), seconds: 3600),
            entry("2", project: "A", start: now.addingTimeInterval(-1800)),  // läuft seit 30 Min
            entry("3", project: "B", start: date(20, 9, calendar: cal), seconds: 7200),  // gestern
        ]
        let summary = summarizeToday(entries, now: now)
        #expect(summary.total == 5400)
        #expect(summary.running?.id == "2")
        #expect(summary.currentTask == 5400)
        #expect(summary.byProject == ["A": 5400])
    }

    @Test func jeTag() {
        let now = date(22, 12, calendar: isoCalendar)
        let days = groupByDay([
            entry("1", project: "A", start: date(21, 9, calendar: isoCalendar), seconds: 3600),
            entry("2", project: nil, start: date(21, 14, calendar: isoCalendar), seconds: 600),
            entry("3", project: "A", start: date(22, 9, calendar: isoCalendar), seconds: 60),
        ], now: now)
        #expect(days[isoCalendar.startOfDay(for: date(21, 9, calendar: isoCalendar))] == ["A": 3600, "": 600])
        #expect(days[isoCalendar.startOfDay(for: now)] == ["A": 60])
    }
}

// MARK: - Offline

@Suite struct OfflineTests {
    @Test func umschaltenUndStoppen() {
        var cache = OfflineCache(key: "test")
        let t0 = date(21, 9), t1 = date(21, 10)
        cache.switchTo(projectId: "A", name: "A", at: t0)
        #expect(cache.entries.count == 1)
        #expect(cache.entries[0].isRunning && cache.entries[0].isLocal)
        #expect(cache.pending == [.start(projectId: "A", at: t0)])

        // anderes Projekt: A stoppen, B starten
        cache.switchTo(projectId: "B", name: "B", at: t1)
        #expect(cache.entries[0].duration == 3600)
        #expect(cache.entries.filter(\.isRunning).map(\.projectId) == ["B"])
        #expect(cache.pending == [.start(projectId: "A", at: t0), .stop(at: t1), .start(projectId: "B", at: t1)])

        // gleiches Projekt: nur stoppen
        cache.switchTo(projectId: "B", name: "B", at: t1)
        #expect(cache.entries.allSatisfy { !$0.isRunning })
        #expect(cache.pending.count == 4)

        // nichts läuft: Stopp ändert nichts
        cache.stopRunning(at: t1)
        #expect(cache.pending.count == 4)
    }

    @Test func netzwerkfehler() {
        #expect(isOfflineError(URLError(.notConnectedToInternet)))
        #expect(isOfflineError(URLError(.timedOut)))
        #expect(!isOfflineError(URLError(.serverCertificateUntrusted)), "Zertifikat ist kein Offline")
        #expect(!isOfflineError(APIError(message: "HTTP 401")))
    }
}

// MARK: - Verbindung

@Suite struct ConnectionTests {
    @Test func urlNormalisieren() {
        #expect(Connection.normalizedURL(" time.example.com/ ") == "https://time.example.com")
        #expect(Connection.normalizedURL("http://localhost:8000//") == "http://localhost:8000")
        #expect(Connection.normalizedURL("  ") == "")
    }

    @Test func unverschluesselt() {
        #expect(Connection.isInsecure("http://time.example.com"))
        #expect(Connection.isInsecure("HTTP://192.168.1.5"))
        #expect(!Connection.isInsecure("https://time.example.com"))
        #expect(!Connection.isInsecure("http://localhost:8000"))
        #expect(!Connection.isInsecure("http://127.0.0.1"))
        #expect(!Connection.isInsecure("http://[::1]:8000"))
    }
}

// MARK: - Anzeige

@Suite struct AnzeigeTests {
    @Test func dauer() {
        #expect(formatDuration(0) == "0:00")
        #expect(formatDuration(3599) == "0:59")
        #expect(formatDuration(27000) == "7:30")
        #expect(formatDuration(-5) == "0:00")
    }

    @Test func farbe() {
        #expect(normalizedHex(" #A1b2C3 ") == "#a1b2c3")
        #expect(normalizedHex("a1b2c3") == "#a1b2c3")
        #expect(normalizedHex("#12345") == nil)
        #expect(normalizedHex("zzzzzz") == nil)
        #expect(NSColor(hex: "#42a5f5")?.hexString == "#42a5f5")
        #expect(NSColor(hex: "42a5f5") == nil)
    }

    @Test func kurznamen() {
        #expect(shortNames(["meetings-hbt"]) == ["hbt"])
        #expect(shortNames(["Abc"]) == ["Abc"])
        #expect(shortNames(["Kunde Eins"], fixed: ["K1"]) == ["K1"])
        let names = shortNames(["Projekt", "Projekte", "Projektion"])
        #expect(Set(names.map { $0.lowercased() }).count == 3, "eindeutig: \(names)")
    }

    @Test func icons() {
        let table = MDI.parse("a\tf001\nkaputt\nb\tzz\nc\tF002\n")
        #expect(table.names == ["a", "c"])
        #expect(table.glyphs["c"] == "\u{F002}")
    }

    @MainActor @Test func versionen() {
        #expect(UpdateChecker.isNewer("2.10.0", than: "2.9.1"))
        #expect(!UpdateChecker.isNewer("2.1", than: "2.1.0"))
        #expect(!UpdateChecker.isNewer("2.1.0", than: "2.1.1"))
        #expect(UpdateChecker.isNewer("3.0.0-beta", than: "2.9"))
    }
}

// MARK: - Einstellungen

@MainActor @Suite struct SettingsTests {
    /// Regression: Begrenzen im didSet lief beim Schreiben per Key-Path endlos (Absturz)
    @Test func begrenzenOhneRekursion() {
        let keys = ["meetingLeadMinutes", "workDays"]
        defer { keys.forEach(UserDefaults.standard.removeObject(forKey:)) }
        let store = SettingsStore()
        store[keyPath: \.meetingLeadMinutes] = 31
        #expect(store.meetingLeadMinutes == 30)
        store[keyPath: \.workDays] = 0
        #expect(store.workDays == 1)
    }

    @Test func meetingSchalter() {
        let store = SettingsStore()
        #expect(store.meetingReminder(.beforeEnd).minutes == store.meetingBeforeEndMinutes)
        #expect(store.meetingReminder(.afterEnd).enabled == store.meetingAfterEndReminders)
    }
}
