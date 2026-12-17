import AppKit

// Chip-Tooltips (voller Projektname) nach 300 ms statt der System-Verzögerung;
// vor NSApplication setzen, damit AppKit den Wert beim Start liest
UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 300])

// Reine Menubar-App: kein Dock-Icon (im Bundle zusätzlich LSUIElement)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = AppController()
app.run()
