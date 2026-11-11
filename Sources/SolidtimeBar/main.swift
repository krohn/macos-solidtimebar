import AppKit

// Reine Menubar-App: kein Dock-Icon (im Bundle zusätzlich LSUIElement)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = AppController()
app.run()
