import SwiftUI

@main
struct TonalApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    init() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: Watchdog.flag), i + 1 < args.count, let pid = pid_t(args[i + 1]) {
            Watchdog.run(guarding: pid)
        }
        #if DEBUG
        Snapshot.runIfAsked()
        #endif
    }

    var body: some Scene {
        MenuBarExtra {
            PanelFrame { PanelView() }.environmentObject(delegate.store)
        } label: {
            Image(systemName: "slider.vertical.3")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor lazy var store = Store()
    private var termSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = store
        // `kill`/`pkill` send SIGTERM: route it through terminate so the output fades instead of cutting.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        termSource = source
    }

    func applicationWillTerminate(_ notification: Notification) { MainActor.assumeIsolated { store.shutdown() } }
}
