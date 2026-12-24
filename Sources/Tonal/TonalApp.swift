import AppKit
import SwiftUI

@main
enum TonalApp {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: Watchdog.flag), i + 1 < args.count, let pid = pid_t(args[i + 1]) {
            Watchdog.run(guarding: pid)
        }
        #if DEBUG
        Snapshot.runIfAsked()
        #endif
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.mainMenu = menu()
        withExtendedLifetime(delegate) { app.run() }
    }

    /// Never shown; it gives text fields their editing keys.
    @MainActor private static func menu() -> NSMenu {
        let bar = NSMenu()
        for (title, items) in [
            ("Tonal", [("Quit Tonal", #selector(NSApplication.terminate), "q")]),
            ("Edit", [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"), ("Cut", #selector(NSText.cut), "x"),
                      ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste), "v"), ("Select All", #selector(NSText.selectAll), "a")]),
        ] {
            let menu = NSMenu(title: title)
            for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = menu
            bar.addItem(holder)
        }
        return bar
    }
}

extension Color {
    /// Curves and "on" marks. Not the system accent: with the Graphite accent that is grey on grey.
    static let mark = Color.blue
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private lazy var store = Store()
    private lazy var panel = StatusPanel(store: store)
    private var termSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A menu bar app that opens without a window looks like one that failed to open.
        let isFirst = UserDefaults.standard.data(forKey: "settings") == nil
        _ = panel
        // macOS's question takes the focus, which closes the panel under it.
        store.onPermissionAnswer = { [weak self] in self?.panel.open() }
        // `kill`/`pkill` send SIGTERM: route it through terminate so the output fades instead of cutting.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        termSource = source
        // The menu bar places the icon a moment later.
        if isFirst { DispatchQueue.main.async { self.panel.open() } }
    }

    /// Opening Tonal again shows the panel. It is also the only way in when the notch hides the icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        panel.open()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) { store.shutdown() }
}
