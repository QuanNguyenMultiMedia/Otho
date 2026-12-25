import AppKit
import SwiftUI

/// Tips go through Ko-fi, which doesn't tell Otho what was paid. So Otho asks once the panel is opened again.
enum Donations {
    static let options = [3, 5, 10].map { TipOption(id: "\($0)", price: "$\($0)", amount: Double($0)) }
    private static let page = URL(string: "https://ko-fi.com/quannguyen9003")!

    /// Ko-fi opens with the amount filled in.
    @MainActor static func open(_ option: TipOption) { NSWorkspace.shared.open(page.appending(path: option.id)) }
}

/// What a new listener sees in place of the panel: the permission, then their headphones.
struct WelcomeSection: View {
    @EnvironmentObject var store: Store
    @State private var isRefused = CapturePermission.status == .denied
    let done: () -> Void

    var body: some View {
        let isAsking = store.needsPermission
        VStack(alignment: .leading, spacing: Look.apart) {
            Greeting(title: isAsking ? "An equalizer for your Mac" : "Which headphones do you use?",
                     line: isAsking ? "To change the sound, Otho needs permission to record system audio. It saves and sends nothing." : "Otho evens out their sound.",
                     isWearing: !isAsking, size: isAsking ? Face.size * 2 : Face.size, isRow: !isAsking)
            if isAsking {
                HStack(spacing: Look.apart) {
                    Button(isRefused ? "Open Settings" : "Continue") { isRefused ? SettingsPage.systemAudio.open() : store.askPermission() }.buttonStyle(Word(chosen: true))
                    Spacer()
                    Button("Quit") { NSApp.terminate(nil) }.buttonStyle(Word(quiet: true))
                }
                .comes(2).transition(Motion.opening)
            } else {
                HeadphoneSection(catalog: store.catalog, close: ("Skip", done)).transition(Motion.opening)
            }
        }
        .padding(.horizontal, Look.inset).padding(.bottom, Look.apart)
        .onChange(of: store.profile.correction?.name) { if $1 != nil { done() } }
    }
}
