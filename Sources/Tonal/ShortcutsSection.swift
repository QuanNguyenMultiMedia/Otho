import AppKit
import SwiftUI
import TonalCore

struct ShortcutsSection: View {
    @EnvironmentObject var store: Store
    @State private var recording: ShortcutAction?
    @State private var monitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row("Equalizer on or off", .toggle)
            row("Next preset", .nextPreset)
            row("Original while held", .original)
        }
        .controlSize(.small)
        .onDisappear(perform: stop)
    }

    private func row(_ name: String, _ action: ShortcutAction) -> some View {
        let shortcut = store.settings.shortcuts[action]
        return HStack(spacing: 8) {
            Text(name)
            Spacer()
            if store.takenShortcuts.contains(action) { Text("In use by another app").font(.caption).foregroundStyle(.red) }
            if shortcut != nil, recording != action {
                Button { store.settings.shortcuts[action] = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).accessibilityLabel("Remove shortcut")
            }
            Button(recording == action ? "Press keys" : shortcut?.label ?? "Record") { recording == action ? stop() : start(action) }
        }
    }

    private func start(_ action: ShortcutAction) {
        stop()
        recording = action
        // The current shortcuts would swallow their own keys.
        store.recordingShortcut = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }
            guard let shortcut = Shortcut(event) else { NSSound.beep(); return nil }
            for (other, s) in store.settings.shortcuts where s.keyCode == shortcut.keyCode && s.modifiers == shortcut.modifiers {
                store.settings.shortcuts[other] = nil
            }
            store.settings.shortcuts[action] = shortcut
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        store.recordingShortcut = false
    }
}
