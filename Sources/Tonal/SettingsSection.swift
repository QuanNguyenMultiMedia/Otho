import AppKit
import SwiftUI
import TonalCore

/// What is set once: how loudness is kept, and the keys.
struct SettingsSection: View {
    @EnvironmentObject var store: Store
    @State private var recording: ShortcutAction?
    @State private var monitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: Look.near) {
            Group {
                Toggle("Even loudness", isOn: $store.settings.levels)
                Toggle("Lower during calls", isOn: $store.settings.ducks)
                Toggle("Open at login", isOn: Binding(get: { store.launchAtLogin }, set: store.setLaunchAtLogin))
            }
            .toggleStyle(DotSwitch())
            Color.clear.frame(height: 0)
            row("Equalizer on or off", .toggle)
            row("Next preset", .nextPreset)
            row("Original while held", .original)
        }
        .animation(Motion.quick, value: recording)
        .animation(Motion.quick, value: store.settings.shortcuts)
        .onDisappear(perform: stop)
    }

    private func row(_ name: String, _ action: ShortcutAction) -> some View {
        let shortcut = store.settings.shortcuts[action]
        return HStack(spacing: 8) {
            Text(name)
            Spacer()
            if store.takenShortcuts.contains(action) { Text("In use by another app").font(.otho(.small)).foregroundStyle(Color.alarm) }
            if shortcut != nil, recording != action {
                Button { store.settings.shortcuts[action] = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 24, height: 24) }
                    .buttonStyle(Press()).accessibilityLabel("Remove shortcut")
            }
            Button(recording == action ? "Press keys" : shortcut?.label ?? "Record") { recording == action ? stop() : start(action) }.buttonStyle(Word(chosen: recording == action))
        }
        .frame(height: 20)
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
