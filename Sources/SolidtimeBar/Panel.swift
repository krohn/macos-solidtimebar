import AppKit
import SwiftUI

/// Popover-Inhalte statt NSMenu: Hauptpanel (Klick auf die Tagessumme) und
/// Firmen-Panel (Klick auf einen Firmen-Chip).

struct PanelProject: Identifiable {
    let id: String
    let name: String
    let color: Color
    let symbol: String
    /// heute getrackte Zeit (vom Server, alle Geräte)
    let seconds: Int
    let running: Bool
    /// Stand von `seconds`; läuft der Timer, zählt die Anzeige ab hier weiter
    let measuredAt: Date
}

struct PanelClient: Identifiable {
    /// "" = ohne Kunde
    let id: String
    let name: String
    let color: Color
    let symbol: String
    /// Summe aller Projekte der Firma heute
    let seconds: Int
    let running: Bool
    /// Stand von `seconds`; läuft ein Timer, zählt die Anzeige ab hier weiter
    let measuredAt: Date
    /// angeheftete Projekte, danach die übrigen sichtbaren
    let pinned: [PanelProject]
    let others: [PanelProject]
    /// alle Projekte des Kunden, auch ausgeblendete und archivierte: Summe vergangener Zeiträume
    let projectIds: [String]

    var hasRows: Bool { !pinned.isEmpty || !others.isEmpty }
}

extension PanelClient {
    /// Dieselbe Firma mit den Zeiten eines anderen Zeitraums, ohne laufenden Timer.
    func period(_ byProject: [String: Int]) -> PanelClient {
        func map(_ p: PanelProject) -> PanelProject {
            PanelProject(
                id: p.id, name: p.name, color: p.color, symbol: p.symbol,
                seconds: byProject[p.id] ?? 0, running: false, measuredAt: p.measuredAt
            )
        }
        let pinned = pinned.map(map)
        let others = others.map(map)
        return PanelClient(
            id: id, name: name, color: color, symbol: symbol,
            seconds: projectIds.reduce(0) { $0 + (byProject[$1] ?? 0) },
            running: false, measuredAt: measuredAt, pinned: pinned, others: others, projectIds: projectIds
        )
    }
}

struct PanelActions {
    /// Timer im Projekt starten bzw. dort stoppen
    let toggle: (String) -> Void
    /// offline gemerkte Aktionen verwerfen
    let discardPending: () -> Void
    let openWeb: () -> Void
    let refresh: () -> Void
    let settings: () -> Void
}

/// wie `MenuHeader.width`
private let panelWidth: CGFloat = 300
/// ab so vielen Zeilen scrollt die Liste
private let maxRows = 14
private let rowHeight: CGFloat = 28
/// Start/Stopp-Knopf; Summenzeilen lassen den Platz frei, damit die Zeiten fluchten
private let buttonSize: CGFloat = 20

/// Dropdown einer Firma: Kopf mit Summe, darunter die Projekte mit Start/Stopp.
struct ClientPanel: View {
    let client: PanelClient
    let toggle: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                MDIIcon(name: client.symbol, size: 14)
                    .foregroundStyle(client.color)
                Text(client.name).font(.headline).lineLimit(1)
                Spacer(minLength: 8)
                ClientTotal(client: client)
            }
            .padding(.horizontal, 6)
            .padding(.top, 2)
            Divider()
            Scrolling(rows: client.pinned.count + client.others.count) {
                ProjectList(client: client, toggle: toggle)
            }
        }
        .padding(8)
        .frame(width: panelWidth)
    }
}

/// Hauptpanel: Kopfbereich, Firmen zum Aufklappen, Aktionen, Version.
struct MainPanel: View {
    let header: MenuHeader
    let clients: [PanelClient]
    /// Fehler oder Hinweis statt der Firmenliste
    let message: String?
    /// „Offline seit 10:42 · 2 Aktionen warten“; nil = online, nichts offen
    let offline: String?
    /// es warten offline gemerkte Aktionen (Knopf „Verwerfen“)
    let hasPending: Bool
    let version: String
    let actions: PanelActions
    @ObservedObject private var history: HistoryModel
    @State private var expanded: Set<String>

    init(
        header: MenuHeader, clients: [PanelClient], message: String?, offline: String?, hasPending: Bool,
        version: String, actions: PanelActions
    ) {
        self.header = header
        self.clients = clients
        self.message = message
        self.offline = offline
        self.hasPending = hasPending
        self.version = version
        self.actions = actions
        history = header.history
        // Firma mit laufendem Timer aufgeklappt
        _expanded = State(initialValue: Set(clients.filter(\.running).map(\.id)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let offline {
                HStack(spacing: 6) {
                    MDIIcon(name: "cloud-off-outline", size: 14)
                    Text(offline).lineLimit(2)
                    Spacer(minLength: 4)
                    if hasPending {
                        Button("Verwerfen …", action: actions.discardPending)
                            .controlSize(.small)
                            .help("Offline gemerkte Starts/Stopps nicht mehr übertragen")
                    }
                }
                .font(.callout)
                .foregroundStyle(.orange)
                .padding(.horizontal, 14)
                .padding(.top, 2)
            }
            Divider().padding(.vertical, 6)

            if let message {
                Text(message)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
            } else {
                // heute: Live-Stand vom Refresh; sonst Zeiten des gewählten Tags bzw. der Woche
                let live = history.isToday
                // vergangen: auch Kunden ohne sichtbare Projekte, sofern Zeit gebucht ist
                let clients = live
                    ? clients.filter(\.hasRows)
                    : clients.map { $0.period(history.periodByProject ?? [:]) }.filter { $0.hasRows || $0.seconds > 0 }
                let rows = clients.count + clients.filter { expanded.contains($0.id) }
                    .reduce(0) { $0 + $1.pinned.count + $1.others.count }
                Scrolling(rows: rows) {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(clients) { client in
                            // ohne withAnimation: Das Popover ändert seine Höhe sofort,
                            // eine animierte Liste ließe den Kopfbereich wackeln
                            ClientRow(client: client, live: live, expanded: expanded.contains(client.id)) {
                                if expanded.contains(client.id) {
                                    expanded.remove(client.id)
                                } else {
                                    expanded.insert(client.id)
                                }
                            }
                            if expanded.contains(client.id) {
                                ProjectList(client: client, live: live, toggle: actions.toggle)
                                    .padding(.leading, 14)
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
            }

            Divider().padding(.vertical, 6)
            VStack(spacing: 1) {
                PanelButton(title: "Solidtime öffnen", symbol: "safari", action: actions.openWeb)
                PanelButton(title: "Aktualisieren", symbol: "arrow.clockwise", key: "r", action: actions.refresh)
                PanelButton(title: "Einstellungen …", symbol: "gearshape", key: ",", action: actions.settings)
                PanelButton(title: "Beenden", symbol: "power", key: "q") { NSApp.terminate(nil) }
            }
            .padding(.horizontal, 8)

            Text(version)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 14)
                .padding(.top, 6)
        }
        .padding(.vertical, 8)
        .frame(width: panelWidth)
    }
}

/// Scrollt erst ab `maxRows` Zeilen; darunter wächst das Popover mit dem Inhalt.
private struct Scrolling<Content: View>: View {
    let rows: Int
    @ViewBuilder let content: Content

    var body: some View {
        if rows > maxRows {
            ScrollView { content }.frame(height: CGFloat(maxRows) * rowHeight)
        } else {
            content
        }
    }
}

/// Angeheftete Projekte, Trennlinie, übrige Projekte.
private struct ProjectList: View {
    let client: PanelClient
    /// false: vergangener Zeitraum, Zeiten kursiv, Start/Stopp gesperrt
    var live = true
    let toggle: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(client.pinned) { p in TimerRow(project: p, live: live) { toggle(p.id) } }
            if !client.pinned.isEmpty && !client.others.isEmpty {
                Divider().padding(.vertical, 3).padding(.horizontal, 8)
            }
            ForEach(client.others) { p in TimerRow(project: p, live: live) { toggle(p.id) } }
            if client.pinned.isEmpty && client.others.isEmpty {
                Text("Keine Projekte").foregroundStyle(.secondary).padding(8)
            }
        }
    }
}

/// Firmenzeile im Hauptpanel: Pfeil, Icon, Name, Summe heute.
private struct ClientRow: View {
    let client: PanelClient
    var live = true
    let expanded: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .animation(.easeOut(duration: 0.15), value: expanded)
                    .frame(width: 10)
                MDIIcon(name: client.symbol, size: 13)
                    .foregroundStyle(client.color)
                Text(client.name).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 8)
                ClientTotal(client: client).italic(!live)
            }
            .rowStyle(highlight: hover ? 0.07 : 0)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Projektzeile mit Start/Stopp-Knopf; Klick auf die ganze Zeile schaltet um.
private struct TimerRow: View {
    let project: PanelProject
    var live = true
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let hover = hover && live
        Button(action: action) {
            HStack(spacing: 8) {
                MDIIcon(name: project.symbol, size: 13)
                    .foregroundStyle(project.color)
                Text(project.name)
                    .fontWeight(project.running ? .semibold : .regular)
                    .lineLimit(1)
                Spacer(minLength: 8)
                DurationText(
                    seconds: project.seconds, since: project.running ? project.measuredAt : nil, blink: true
                )
                .italic(!live)
                .foregroundStyle(project.seconds >= 60 || project.running ? .secondary : .tertiary)
                Image(systemName: project.running ? "stop.fill" : "play.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(project.running ? Color.white : (hover ? Color.primary : Color.secondary))
                    .frame(width: buttonSize, height: buttonSize)
                    .background(Circle().fill(
                        project.running ? Color.red.opacity(0.85) : Color.primary.opacity(hover ? 0.12 : 0.05)
                    ))
                    .opacity(live ? 1 : 0.4)
            }
            .rowStyle(highlight: hover ? 0.07 : 0, tint: project.running ? project.color.opacity(0.18) : nil)
        }
        .buttonStyle(.plain)
        .disabled(!live)
        .onHover { self.hover = $0 }
        .help(!live ? "Timer nur in der Ansicht „Heute“" : project.running ? "Timer stoppen" : "Timer starten")
    }
}

/// Firmensumme fett, mit Leerraum statt Knopf, damit sie mit den Projektzeiten fluchtet.
private struct ClientTotal: View {
    let client: PanelClient

    var body: some View {
        HStack(spacing: 8) {
            DurationText(seconds: client.seconds, since: client.running ? client.measuredAt : nil)
                .fontWeight(.bold)
            Color.clear.frame(width: buttonSize, height: 1)
        }
    }
}

/// Zeit als `h:mm`. Mit `since` zählt sie sekündlich weiter (laufender Timer,
/// zwischen zwei Refreshs); mit `blink` blinkt dann der Doppelpunkt.
private struct DurationText: View {
    let seconds: Int
    var since: Date?
    var blink = false

    var body: some View {
        if let since {
            TimelineView(.periodic(from: since, by: 1)) { context in
                let elapsed = max(Int(context.date.timeIntervalSince(since)), 0)
                label(seconds + elapsed, colonVisible: !blink || elapsed % 2 == 0)
            }
        } else {
            label(seconds, colonVisible: true)
        }
    }

    private func label(_ seconds: Int, colonVisible: Bool) -> some View {
        let s = max(seconds, 0)
        // Doppelpunkt nur ausblenden, nicht entfernen: Breite bleibt gleich
        return HStack(spacing: 0) {
            Text("\(s / 3600)")
            Text(":").opacity(colonVisible ? 1 : 0)
            Text(String(format: "%02d", (s % 3600) / 60))
        }
        .monospacedDigit()
    }
}

/// Aktion im Hauptpanel mit Tastenkürzel (⌘ + Taste).
private struct PanelButton: View {
    let title: String
    let symbol: String
    var key: Character?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let button = Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 16).foregroundStyle(.secondary)
                Text(title)
                Spacer()
                if let key {
                    Text("⌘\(String(key).uppercased())").foregroundStyle(.tertiary)
                }
            }
            .rowStyle(highlight: hover ? 0.07 : 0)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        if let key {
            button.keyboardShortcut(KeyEquivalent(key), modifiers: .command)
        } else {
            button
        }
    }
}

private extension View {
    /// Einheitliche Zeile: Höhe, Innenabstand, Hover- bzw. Farbhintergrund.
    func rowStyle(highlight: Double, tint: Color? = nil) -> some View {
        padding(.horizontal, 6)
            .frame(height: rowHeight - 2)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(tint ?? Color.primary.opacity(highlight))
            )
            .contentShape(Rectangle())
    }
}
