import AppKit
import SwiftUI

/// Le dessin occupe toute la fenêtre, barre de titre comprise.
private final class Board<V: View>: NSHostingView<V> { override var safeAreaInsets: NSEdgeInsets { NSEdgeInsetsZero } }

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    func applicationDidFinishLaunching(_ n: Notification) {
        let quiet = ProcessInfo.processInfo.environment["BOBINE_MUTE"] != nil      // un essai muet reste derrière
        window = NSWindow(contentRect: CGRect(origin: .zero, size: ContentView.size), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Bobine"; window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true; window.isReleasedWhenClosed = false
        window.contentView = Board(rootView: ContentView(store: .shared)); window.setContentSize(ContentView.size)
        window.center(); window.setFrameAutosaveName("magneto")
        if quiet { window.orderFront(nil) } else { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { Store.shared.key($0) ? nil : $0 }
        DispatchQueue.main.async { self.window.makeFirstResponder(nil) }
    }
    func applicationWillTerminate(_ n: Notification) { Store.shared.quit() }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }

    static func menu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let m = NSMenu(title: title), i = NSMenuItem(); for (t, s, k) in items { m.addItem(withTitle: t, action: s, keyEquivalent: k) }; i.submenu = m; bar.addItem(i)
        }
        add("Bobine", [("À propos de Bobine", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""), ("Masquer Bobine", #selector(NSApplication.hide(_:)), "h"), ("Quitter Bobine", #selector(NSApplication.terminate(_:)), "q")])
        add("Édition", [("Couper", #selector(NSText.cut(_:)), "x"), ("Copier", #selector(NSText.copy(_:)), "c"), ("Coller", #selector(NSText.paste(_:)), "v"), ("Tout sélectionner", #selector(NSText.selectAll(_:)), "a")])
        add("Fenêtre", [("Réduire", #selector(NSWindow.performMiniaturize(_:)), "m"), ("Fermer", #selector(NSWindow.performClose(_:)), "w")])
        return bar
    }
}
