import AppKit

// Chip-Tooltips (voller Projektname) nach 300 ms statt der System-Verzögerung;
// vor NSApplication setzen, damit AppKit den Wert beim Start liest
UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 300])

// Reine Menubar-App: kein Dock-Icon (im Bundle zusätzlich LSUIElement)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

// Unsichtbares Hauptmenü: Ohne „Bearbeiten“-Menü leitet AppKit ⌘C/⌘V/⌘X/⌘A/⌘Z
// nicht an Textfelder weiter (z. B. Token einfügen in den Einstellungen)
let editMenu = NSMenu(title: "Bearbeiten")
editMenu.addItem(withTitle: "Widerrufen", action: Selector(("undo:")), keyEquivalent: "z")
editMenu.addItem(withTitle: "Wiederholen", action: Selector(("redo:")), keyEquivalent: "Z")
editMenu.addItem(.separator())
editMenu.addItem(withTitle: "Ausschneiden", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
editMenu.addItem(withTitle: "Kopieren", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
editMenu.addItem(withTitle: "Einsetzen", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
editMenu.addItem(withTitle: "Alles auswählen", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
let editItem = NSMenuItem()
editItem.submenu = editMenu
let mainMenu = NSMenu()
mainMenu.addItem(NSMenuItem())  // erster Eintrag = App-Menü
mainMenu.addItem(editItem)
app.mainMenu = mainMenu
let controller = AppController()
app.run()
