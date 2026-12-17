import AppKit
import ServiceManagement
import SwiftUI

/// Lokale Einstellungen (pro Gerät in `UserDefaults`): Favoriten samt
/// Pill-Reihenfolge, eigene Kürzel und im Menü ausgeblendete Projekte.
@MainActor
final class SettingsStore: ObservableObject {
    private static let favoritesKey = "favoriteProjectIds"
    private static let abbreviationsKey = "projectAbbreviations"
    private static let hiddenKey = "hiddenProjectIds"
    private static let clientIconsKey = "clientIcons"

    /// Favoriten in Pill-Reihenfolge
    @Published var favorites: [String] {
        didSet { UserDefaults.standard.set(favorites, forKey: Self.favoritesKey); onChange?() }
    }
    /// eigene Kürzel je Projekt-ID (max. 3 Zeichen); fehlt eins, wird es berechnet
    @Published var abbreviations: [String: String] {
        didSet { UserDefaults.standard.set(abbreviations, forKey: Self.abbreviationsKey); onChange?() }
    }
    /// Projekte, die im Menü nicht erscheinen
    @Published var hidden: Set<String> {
        didSet { UserDefaults.standard.set(Array(hidden), forKey: Self.hiddenKey); onChange?() }
    }
    /// Icon-Form je Kunden-ID ("" = ohne Kunde), gilt für alle Projekte des Kunden
    @Published var clientIcons: [String: String] {
        didSet { UserDefaults.standard.set(clientIcons, forKey: Self.clientIconsKey); onChange?() }
    }
    /// aktive Projekte vom Server (setzt der AppController nach dem Laden)
    @Published var projects: [ProjectWithClient] = []
    /// aktuell in der Pill gezeigte Kürzel je Projekt-ID (Platzhalter im Kürzel-Feld)
    @Published var shownAbbreviations: [String: String] = [:]

    /// Pill und Menü neu aufbauen
    var onChange: (() -> Void)?

    init() {
        let d = UserDefaults.standard
        favorites = d.stringArray(forKey: Self.favoritesKey) ?? []
        abbreviations = d.dictionary(forKey: Self.abbreviationsKey) as? [String: String] ?? [:]
        hidden = Set(d.stringArray(forKey: Self.hiddenKey) ?? [])
        clientIcons = d.dictionary(forKey: Self.clientIconsKey) as? [String: String] ?? [:]
    }

    /// Icon-Form des Projekts über seinen Kunden; nil = Standard-Punkt.
    func symbol(for project: Project) -> String? {
        clientIcons[project.clientId ?? ""]
    }

    /// Kunden der geladenen Projekte (id, Name) in Menü-Reihenfolge
    var clients: [(id: String, name: String)] {
        var seen = Set<String>()
        return projects.compactMap { p in
            let id = p.project.clientId ?? ""
            guard seen.insert(id).inserted else { return nil }
            return (id, p.clientName.isEmpty ? "Ohne Kunde" : p.clientName)
        }
    }

    func abbreviation(for id: String) -> String? {
        abbreviations[id].flatMap { $0.isEmpty ? nil : $0 }
    }

    func toggleFavorite(_ id: String) {
        if favorites.contains(id) {
            favorites.removeAll { $0 == id }
        } else {
            favorites.append(id)
        }
    }
}

/// Fenster „Einstellungen“; wird beim ersten Öffnen erzeugt und danach wiederverwendet.
@MainActor
final class SettingsWindow {
    private var window: NSWindow?
    private let store: SettingsStore

    init(store: SettingsStore) {
        self.store = store
    }

    func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(store: store)))
            w.title = "SolidtimeBar – Einstellungen"
            w.styleMask = [.titled, .closable, .resizable]
            w.setContentSize(NSSize(width: 520, height: 560))
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        // Menubar-App ohne Dock-Icon: explizit nach vorne holen
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        // kein Fokus im ersten Kürzel-Feld, sonst ändert ein Tastendruck das Kürzel
        DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(nil) }
    }
}

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchError: String?
    /// gerade per Drag & Drop verschobener Favorit
    @State private var dragging: String?

    private var favoriteProjects: [Project] {
        store.favorites.compactMap { id in store.projects.first(where: { $0.project.id == id })?.project }
    }

    private var otherProjects: [ProjectWithClient] {
        store.projects.filter { !store.favorites.contains($0.project.id) }
    }

    var body: some View {
        Form {
            Section {
                if favoriteProjects.isEmpty {
                    Text("Noch keine Favoriten – unten per Stern hinzufügen.").foregroundStyle(.secondary)
                }
                ForEach(favoriteProjects, id: \.id) { p in
                    ProjectRow(store: store, project: p, ordering: true)
                        .onDrag {
                            dragging = p.id
                            return NSItemProvider(object: p.id as NSString)
                        }
                        .onDrop(of: [.text], delegate: FavoriteDropDelegate(
                            target: p.id, store: store, dragging: $dragging
                        ))
                }
            } header: {
                Text("Favoriten in der Leiste")
            } footer: {
                Text("Reihenfolge per Ziehen = Reihenfolge in der Pill. Heute gebuchte Projekte erscheinen dahinter.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Weitere Projekte") {
                if store.projects.isEmpty {
                    Text("Projekte werden geladen …").foregroundStyle(.secondary)
                }
                ForEach(otherProjects, id: \.project.id) { p in
                    ProjectRow(store: store, project: p.project, client: p.clientName)
                }
            }

            Section {
                ForEach(store.clients, id: \.id) { client in
                    ClientIconRow(store: store, clientId: client.id, name: client.name)
                }
            } header: {
                Text("Kunden-Icons")
            } footer: {
                Text("Die Form gilt für alle Projekte des Kunden, gefärbt in der jeweiligen Projektfarbe.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Allgemein") {
                Toggle("Beim Anmelden starten", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in setLaunchAtLogin(on) }
                if let launchError {
                    Text(launchError).font(.caption).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 460, minHeight: 400)
    }

    /// Autostart per Login-Item (SMAppService) an-/ausschalten.
    private func setLaunchAtLogin(_ on: Bool) {
        let service = SMAppService.mainApp
        do {
            if on { try service.register() } else { try service.unregister() }
            launchError = nil
        } catch {
            launchError = "Autostart fehlgeschlagen: \(error.localizedDescription)"
        }
        // Muss der Nutzer erst in den Systemeinstellungen zustimmen, dorthin führen
        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
        launchAtLogin = service.status == .enabled
    }
}

/// Eine Projektzeile: Favorit-Stern, Name, eigenes Kürzel, Sichtbarkeit im Menü.
private struct ProjectRow: View {
    @ObservedObject var store: SettingsStore
    let project: Project
    var client: String?
    /// Griff zum Umsortieren (nur bei Favoriten)
    var ordering = false

    var body: some View {
        let isFavorite = store.favorites.contains(project.id)
        HStack(spacing: 8) {
            if ordering {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.tertiary)
                    .help("Ziehen, um die Reihenfolge in der Pill zu ändern")
            }

            Button {
                store.toggleFavorite(project.id)
            } label: {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .foregroundStyle(isFavorite ? .yellow : .secondary)
            }
            .buttonStyle(.plain)
            .help(isFavorite ? "Aus der Leiste entfernen" : "In der Leiste anzeigen")

            Image(systemName: store.symbol(for: project) ?? ProjectIcon.fallback)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Color(nsColor: NSColor(hex: project.color) ?? .tertiaryLabelColor))
                .frame(width: 12)
            VStack(alignment: .leading, spacing: 0) {
                Text(project.name).lineLimit(1)
                if let client, !client.isEmpty {
                    Text(client).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()

            TextField("Kürzel", text: abbreviationBinding, prompt: Text(store.shownAbbreviations[project.id] ?? "auto"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 48)
                .multilineTextAlignment(.center)
                .help("Kürzel in der Pill (max. 3 Zeichen, leer = automatisch)")

            Toggle("Im Menü", isOn: visibleBinding)
                .toggleStyle(.checkbox)
                .help("Projekt im Dropdown-Menü anzeigen")
        }
    }

    private var abbreviationBinding: Binding<String> {
        Binding(
            get: { store.abbreviations[project.id] ?? "" },
            set: { value in
                let trimmed = String(value.trimmingCharacters(in: .whitespaces).prefix(3))
                store.abbreviations[project.id] = trimmed.isEmpty ? nil : trimmed
            }
        )
    }

    private var visibleBinding: Binding<Bool> {
        Binding(
            get: { !store.hidden.contains(project.id) },
            set: { visible in
                if visible { store.hidden.remove(project.id) } else { store.hidden.insert(project.id) }
            }
        )
    }
}

/// Sortiert Favoriten live um, sobald der gezogene Eintrag über einen anderen fährt.
private struct FavoriteDropDelegate: DropDelegate {
    let target: String
    let store: SettingsStore
    @Binding var dragging: String?

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target,
              let from = store.favorites.firstIndex(of: dragging),
              let to = store.favorites.firstIndex(of: target)
        else { return }
        withAnimation {
            store.favorites.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

/// Kunde mit Auswahl der Icon-Form aus den Vorschlägen.
private struct ClientIconRow: View {
    @ObservedObject var store: SettingsStore
    let clientId: String
    let name: String

    var body: some View {
        let selected = store.clientIcons[clientId] ?? ProjectIcon.fallback
        HStack(spacing: 8) {
            Text(name).lineLimit(1)
            Spacer()
            HStack(spacing: 2) {
                ForEach(ProjectIcon.choices, id: \.self) { symbol in
                    Button {
                        // Standard (Punkt) nicht speichern
                        store.clientIcons[clientId] = symbol == ProjectIcon.fallback ? nil : symbol
                    } label: {
                        Image(systemName: symbol)
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 20, height: 20)
                            .foregroundStyle(symbol == selected ? Color.white : Color.secondary)
                            .background(
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(symbol == selected ? Color.accentColor : Color.clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
