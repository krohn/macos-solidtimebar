import AppKit
import SwiftUI

/// Gezeigter Zeitraum im Kopfbereich (Tag oder Woche) samt wochenweise
/// geladenen Zeiten. Die laufende Woche setzt der Refresh, ältere Wochen
/// werden beim Blättern geladen und zwischengespeichert.
@MainActor
final class HistoryModel: ObservableObject {
    enum Mode: Hashable {
        case day, week
    }

    @Published var mode: Mode = .day {
        didSet { ensureLoaded() }
    }
    /// Tagesbeginn des gezeigten Tags; in der Wochenansicht ein Tag der Woche
    @Published private(set) var day = isoCalendar.startOfDay(for: Date())
    @Published private(set) var weeks: [Date: WeekDays] = [:]
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    /// Arbeitstage pro Woche (aus den Einstellungen)
    @Published var workDays = 5
    /// Tagessoll in Sekunden je Wochentag (1 = Sonntag); 0 = keine Soll-Linie
    @Published var targets: [Int: Int] = [:]

    /// Tagessoll eines Tags in Sekunden
    func target(_ day: Date) -> Int {
        targets[isoCalendar.component(.weekday, from: day)] ?? 0
    }

    /// lädt eine Woche (Wochenbeginn) vom Server
    var load: ((Date) async throws -> WeekDays)?
    /// Projekt-Zeiten als Balkensegmente (Name, Farbe; absteigend)
    var segments: ([String: Int]) -> [DistributionBar.Segment] = { _ in [] }

    var today: Date { isoCalendar.startOfDay(for: Date()) }

    var canGoForward: Bool {
        mode == .day ? day < today : isoWeekStart(day) < isoWeekStart(today)
    }

    /// Zeiten eines Tags; nil, solange seine Woche nicht geladen ist.
    func byProject(_ day: Date) -> [String: Int]? {
        weeks[isoWeekStart(day)].map { $0[day] ?? [:] }
    }

    /// Nur in der Tagesansicht von heute lassen sich Timer starten und stoppen.
    var isToday: Bool { mode == .day && day == today }

    /// Zeiten je Projekt im gezeigten Tag bzw. der gezeigten Woche; nil, solange nicht geladen.
    var periodByProject: [String: Int]? {
        var sum: [String: Int] = [:]
        for d in mode == .day ? [day] : weekDays {
            guard let byProject = byProject(d) else { return nil }
            sum.merge(byProject, uniquingKeysWith: +)
        }
        return sum
    }

    /// Die sieben Tage (Mo–So) der gezeigten Woche.
    var weekDays: [Date] {
        let start = isoWeekStart(day)
        return (0..<7).map { isoCalendar.date(byAdding: .day, value: $0, to: start)! }
    }

    /// Einen Tag bzw. eine Woche vor (+1) oder zurück (-1), nie in die Zukunft.
    func step(_ n: Int) {
        let next = isoCalendar.date(byAdding: mode == .day ? .day : .weekOfYear, value: n, to: day)!
        day = min(next, today)
        ensureLoaded()
    }

    func showDay(_ date: Date) {
        day = date
        mode = .day
    }

    /// Beim Öffnen des Panels: zurück auf heute; fehlgeschlagene Wochen erneut versuchen.
    func reset() {
        failed = []
        day = today
        mode = .day
        error = nil
    }

    func store(week start: Date, days: WeekDays) {
        weeks[start] = days
    }

    /// Anderes Konto bzw. andere Instanz: alles verwerfen.
    func removeAll() {
        weeks = [:]
        failed = []
    }

    /// Nach „Aktualisieren“: ältere Wochen neu laden, sobald sie gezeigt werden.
    func clearCache() {
        weeks = weeks.filter { $0.key == isoWeekStart(today) }
        failed = []
    }

    /// Wochen, deren Laden fehlschlug: kein neuer Versuch bis `reset`/`clearCache`,
    /// sonst lädt `ensureLoaded` ohne Netz endlos neu
    private var failed: Set<Date> = []

    /// Wochen, die `preload` gerade lädt
    @Published private(set) var preloading: Set<Date> = []

    /// Eine Woche im Hintergrund laden, ohne Ladeanzeige und Fehler im Panel
    /// (Vorschau in den Einstellungen).
    func preload(week start: Date) {
        guard weeks[start] == nil, !failed.contains(start), !preloading.contains(start), let load else { return }
        preloading.insert(start)
        Task {
            do {
                weeks[start] = try await load(start)
            } catch {
                failed.insert(start)
            }
            preloading.remove(start)
        }
    }

    private func ensureLoaded() {
        let start = isoWeekStart(day)
        guard weeks[start] == nil, !failed.contains(start), !loading, let load else { return }
        loading = true
        error = nil
        Task {
            do {
                weeks[start] = try await load(start)
            } catch {
                failed.insert(start)
                self.error = isOfflineError(error)
                    ? "Offline – diese Woche ist nicht zwischengespeichert"
                    : "Laden fehlgeschlagen: \(error.localizedDescription)"
            }
            loading = false
            // inzwischen weitergeblättert: die neue Woche nachladen
            ensureLoaded()
        }
    }
}

/// Kopfbereich des Hauptpanels: Tag oder Woche zum Blättern und laufender Timer.
struct MenuHeader: View {
    static let width: CGFloat = 300

    @ObservedObject var history: HistoryModel
    let running: (project: String, description: String?, color: Color, symbol: String)?
    let error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            navigation
            totals
            chart
            status
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .frame(width: Self.width, alignment: .leading)
    }

    /// ‹ Zeitraum › und Umschalter Tag/Woche
    private var navigation: some View {
        HStack(spacing: 4) {
            Button { history.step(-1) } label: { Image(systemName: "chevron.left") }
                .help(history.mode == .day ? "Vorheriger Tag" : "Vorherige Woche")
            Text(periodLabel)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .frame(minWidth: 110)
            Button { history.step(1) } label: { Image(systemName: "chevron.right") }
                .disabled(!history.canGoForward)
                .help(history.mode == .day ? "Nächster Tag" : "Nächste Woche")
            Spacer()
            Picker("Zeitraum", selection: $history.mode) {
                Text("Tag").tag(HistoryModel.Mode.day)
                Text("Woche").tag(HistoryModel.Mode.week)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
        }
        .buttonStyle(.borderless)
    }

    private var periodLabel: String {
        let today = history.today
        switch history.mode {
        case .day:
            if history.day == today { return "Heute" }
            if history.day == isoCalendar.date(byAdding: .day, value: -1, to: today) { return "Gestern" }
            return Self.dayFormatter.string(from: history.day)
        case .week:
            let start = isoWeekStart(history.day)
            if start == isoWeekStart(today) { return "Diese Woche" }
            let end = isoCalendar.date(byAdding: .day, value: 6, to: start)!
            let week = isoCalendar.component(.weekOfYear, from: start)
            return "KW \(week) · \(Self.shortDate.string(from: start))–\(Self.shortDate.string(from: end))"
        }
    }

    /// Links die Summe des Zeitraums, rechts Wochensumme bzw. Schnitt pro Arbeitstag.
    private var totals: some View {
        let weekTotals = history.weekDays.compactMap { history.byProject($0) }.map { $0.values.reduce(0, +) }
        let weekLoaded = weekTotals.count == 7
        let weekTotal = weekLoaded ? weekTotals.reduce(0, +) : nil
        let left: Int?
        let leftColor: Color
        let rightLabel: String
        let right: Int?
        switch history.mode {
        case .day:
            left = history.byProject(history.day).map { $0.values.reduce(0, +) }
            leftColor = left.map { Color(nsColor: WorkStatus(totalSeconds: $0).color) } ?? .secondary
            rightLabel = "Woche"
            right = weekTotal
        case .week:
            left = weekTotal
            leftColor = .primary
            rightLabel = "Ø pro Arbeitstag"
            right = weekTotal.map { $0 / max(history.workDays, 1) }
        }
        return HStack(alignment: .firstTextBaseline) {
            Text(left.map(formatDuration) ?? "–:––")
                .font(.system(size: 22, weight: .semibold).monospacedDigit())
                .foregroundStyle(leftColor)
            Spacer()
            Text(rightLabel).font(.caption).foregroundStyle(.secondary)
            Text(right.map(formatDuration) ?? "–:––").font(.system(size: 15, weight: .medium).monospacedDigit())
        }
    }

    @ViewBuilder private var chart: some View {
        if let error = history.error {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.red).lineLimit(2)
        } else if history.mode == .day {
            if let byProject = history.byProject(history.day) {
                let segments = history.segments(byProject)
                if segments.isEmpty {
                    Text("Keine Zeiten gebucht").font(.caption).foregroundStyle(.tertiary)
                } else {
                    DistributionBar(segments: segments, target: history.target(history.day))
                }
            } else {
                loadingIndicator
            }
        } else if history.weekDays.allSatisfy({ history.byProject($0) != nil }) {
            WeekChart(
                days: history.weekDays.map { ($0, history.segments(history.byProject($0) ?? [:])) },
                today: history.today,
                target: history.target,
                onSelect: history.showDay
            )
        } else {
            loadingIndicator
        }
    }

    private var loadingIndicator: some View {
        ProgressView().controlSize(.small).frame(maxWidth: .infinity)
    }

    @ViewBuilder private var status: some View {
        if let error {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.red)
                .lineLimit(2)
        } else if let running {
            HStack(spacing: 8) {
                MDIIcon(name: running.symbol, size: 13).foregroundStyle(running.color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(running.project).font(.callout.weight(.medium)).lineLimit(1)
                    if let description = running.description, description != running.project {
                        Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        } else {
            Label("Kein laufender Timer", systemImage: "pause.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EEE, d. MMM"
        return f
    }()

    private static let shortDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "d.M."
        return f
    }()
}

/// Sieben Säulen Mo–So, gestapelt nach Projektfarben. Hover zeigt den Tag,
/// Klick öffnet ihn in der Tagesansicht.
struct WeekChart: View {
    let days: [(date: Date, segments: [DistributionBar.Segment])]
    let today: Date
    /// Tagessoll je Tag in Sekunden als rote Linie; 0 = keine
    let target: (Date) -> Int
    let onSelect: (Date) -> Void
    @State private var hovered: Date?

    private static let height: CGFloat = 56
    /// Skala mindestens 8 h, damit kurze Wochen nicht übertrieben hoch wirken
    private static let minScale = 8 * 3600

    private static let weekday: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EEEEEE"
        return f
    }()

    private func total(_ segments: [DistributionBar.Segment]) -> Int {
        segments.reduce(0) { $0 + $1.seconds }
    }

    var body: some View {
        // Skala mit Luft über dem Soll, damit die Linie nicht am oberen Rand klebt
        let targets = days.map { target($0.date) }
        let maxTarget = targets.max() ?? 0
        let scale = CGFloat(max(days.map { total($0.segments) }.max() ?? 0, Self.minScale, maxTarget * 9 / 8))
        // Wert rechts nur bei einheitlichem Soll; sonst steht er beim Hovern unten
        let uniform = Set(targets.filter { $0 > 0 }).count == 1 ? maxTarget : 0
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(days, id: \.date) { day in
                    VStack(spacing: 3) {
                        column(day.segments, target: target(day.date), scale: scale)
                            .opacity(hovered == nil || hovered == day.date ? 1 : 0.45)
                        Text(Self.weekday.string(from: day.date).replacingOccurrences(of: ".", with: ""))
                            .font(.caption2.weight(day.date == today ? .bold : .regular))
                            .foregroundStyle(day.date > today ? .tertiary : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside {
                            hovered = day.date
                        } else if hovered == day.date {
                            hovered = nil
                        }
                    }
                    .onTapGesture { if day.date <= today { onSelect(day.date) } }
                }
            }
            // Wert der Soll-Linie rechts über der Linie
            .overlay(alignment: .topTrailing) {
                if uniform > 0 {
                    TargetLabel(seconds: uniform)
                        .offset(y: Self.height - Self.height * CGFloat(uniform) / scale - TargetLabel.height - 1)
                }
            }

            // feste Höhe, damit das Panel beim Hovern nicht springt
            Group {
                if let hovered, let day = days.first(where: { $0.date == hovered }) {
                    HStack {
                        Text(MenuHeader.dayFormatter.string(from: day.date))
                        Spacer()
                        let goal = target(day.date)
                        Text(goal > 0 ? "\(formatDuration(total(day.segments))) / \(formatDuration(goal)) h" : "\(formatDuration(total(day.segments))) h")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                } else {
                    let worked = days.filter { total($0.segments) > 0 }.count
                    Text(worked == 1 ? "1 Tag gebucht" : "\(worked) Tage gebucht").foregroundStyle(.tertiary)
                }
            }
            .font(.caption)
            .frame(height: 14)
        }
    }

    /// Säule mit Projektsegmenten von unten nach oben auf grauer Spur.
    private func column(_ segments: [DistributionBar.Segment], target: Int, scale: CGFloat) -> some View {
        VStack(spacing: 1) {
            Spacer(minLength: 0)
            ForEach(segments.reversed()) { segment in
                Rectangle()
                    .fill(segment.color)
                    .frame(height: max(Self.height * CGFloat(segment.seconds) / scale, 1))
            }
        }
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(alignment: .bottom) {
            if target > 0 {
                // je Säule um den halben Abstand verlängert: ergibt eine durchgehende Linie
                Rectangle()
                    .fill(Color.red)
                    .frame(height: 1)
                    .padding(.horizontal, -3)
                    .offset(y: -Self.height * CGFloat(target) / scale)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Kleiner roter Wert der Soll-Linie (Tagessoll als `h:mm`).
struct TargetLabel: View {
    static let height: CGFloat = 10
    let seconds: Int

    var body: some View {
        Text(formatDuration(seconds))
            .font(.system(size: 8, weight: .semibold).monospacedDigit())
            .foregroundStyle(Color.red)
            .padding(.horizontal, 2)
            .frame(height: Self.height)
            .background(RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: .windowBackgroundColor).opacity(0.85)))
            .fixedSize()
            .allowsHitTesting(false)
            .help("Tagessoll")
    }
}

/// Balken über die volle Breite: Anteil der Projekte an der heutigen Zeit.
/// Hover zeigt Projektname und Stunden in der Zeile darunter.
struct DistributionBar: View {
    struct Segment: Identifiable {
        let id: String
        let name: String
        let color: Color
        let seconds: Int
    }

    let segments: [Segment]
    /// Tagessoll in Sekunden: Der Balken reicht dann bis max(Summe, Soll),
    /// eine rote Marke zeigt das Soll; 0 = Balken zeigt nur die Anteile
    var target = 0
    @State private var hovered: Segment?

    private var total: Int { max(segments.reduce(0) { $0 + $1.seconds }, 1) }
    private var scale: Int { max(total, target) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let gaps = CGFloat(segments.count - 1)
                let available = geo.size.width - gaps
                HStack(spacing: 1) {
                    ForEach(segments) { segment in
                        Rectangle()
                            .fill(segment.color)
                            .opacity(hovered == nil || hovered?.id == segment.id ? 1 : 0.35)
                            .frame(width: max(available * CGFloat(segment.seconds) / CGFloat(scale), 1))
                            .contentShape(Rectangle())
                            .onHover { inside in
                                if inside {
                                    hovered = segment
                                } else if hovered?.id == segment.id {
                                    hovered = nil
                                }
                            }
                    }
                    Spacer(minLength: 0)
                }
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
                .overlay(alignment: .leading) {
                    if target > 0 {
                        Rectangle()
                            .fill(Color.red)
                            .frame(width: 2, height: 12)
                            .offset(x: min(geo.size.width * CGFloat(target) / CGFloat(scale), geo.size.width - 2))
                            .allowsHitTesting(false)
                    }
                }
                // Wert der Soll-Marke über dem Balken, endet an der Marke
                .overlay(alignment: .topTrailing) {
                    if target > 0 {
                        let marker = min(geo.size.width * CGFloat(target) / CGFloat(scale), geo.size.width - 2)
                        TargetLabel(seconds: target)
                            .offset(x: marker - geo.size.width - 3, y: -TargetLabel.height - 3)
                    }
                }
            }
            .frame(height: 8)

            // feste Höhe, damit das Panel beim Hovern nicht springt
            Group {
                if let hovered {
                    HStack(spacing: 6) {
                        Circle().fill(hovered.color).frame(width: 7, height: 7)
                        Text(hovered.name).lineLimit(1)
                        Spacer()
                        Text("\(formatDuration(hovered.seconds)) h · \(hovered.seconds * 100 / total) %")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(segments.count == 1 ? "1 Projekt" : "\(segments.count) Projekte")
                        .foregroundStyle(.tertiary)
                }
            }
            .font(.caption)
            .frame(height: 14)
        }
    }
}
