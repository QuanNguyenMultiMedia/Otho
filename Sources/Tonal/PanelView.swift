import SwiftUI
import TonalCore

struct PanelView: View {
    @EnvironmentObject var store: Store
    @State var selected: UUID?
    @State private var naming = false
    @State private var newName = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if store.expanded == .output {
                OutputSection().padding(.top, 12).transition(.scale(scale: 0.96, anchor: .topLeading).combined(with: .opacity))
            }
            if let error = store.error {
                HStack(alignment: .firstTextBaseline) {
                    Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    if store.faulted { Spacer(); Button("Restart", action: store.restartAudio).controlSize(.small) }
                }
                .padding(.top, 12)
            }
            if store.needsPermission {
                HStack(alignment: .firstTextBaseline) {
                    Text("Tonal needs permission to record system audio.").font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Open Settings") { NSWorkspace.shared.open(CapturePermission.settingsPage) }.controlSize(.small)
                }
                .padding(.top, 12)
            }
            if case .tasting(let test, let side) = store.listening {
                TastingView(test: test, side: side).padding(.top, 24)
            } else {
                equalizer
            }
            Divider().padding(.vertical, 24)
            AppsList()
            Divider().padding(.top, 24).padding(.bottom, 12)
            footer
            if store.expanded == .shortcuts {
                ShortcutsSection().padding(.top, 12).transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
            }
        }
        .padding(16)
        .frame(width: 380)
        .animation(.easeOut(duration: 0.2), value: naming)
        .animation(.easeOut(duration: 0.2), value: store.expanded)
        .onChange(of: store.outputUID) { selected = nil; naming = false }
        .background { undoKeys }
    }

    /// ⌘Z and ⇧⌘Z for the curve; text fields keep theirs.
    private var undoKeys: some View {
        Group {
            Button("Undo", action: store.undo).keyboardShortcut("z", modifiers: .command)
            Button("Redo", action: store.redo).keyboardShortcut("z", modifiers: [.command, .shift])
        }
        .disabled(naming || store.expanded == .headphones || store.listening != .normal)
        .opacity(0).accessibilityHidden(true)
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Tonal").font(.headline)
                Button { store.expanded = store.expanded == .output ? nil : .output } label: {
                    HStack(spacing: 4) {
                        Text(store.outputName).lineLimit(1)
                        Image(systemName: store.expanded == .output ? "chevron.up" : "chevron.down").imageScale(.small)
                    }
                    .font(.caption).foregroundStyle(.secondary).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Output: \(store.outputName)")
            }
            Spacer()
            Image(systemName: "speaker.wave.2").foregroundStyle(.secondary)
            Slider(value: $store.profile.volume, in: 0...2).frame(width: 120).help("Master volume, up to 200%")
                .accessibilityLabel("Master volume")
            Text(store.profile.volume, format: .percent.precision(.fractionLength(0)))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                .onTapGesture(count: 2) { store.profile.volume = 1 }
        }
    }

    private var equalizer: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Equalizer").font(.subheadline.weight(.semibold))
                Spacer()
                CompareButton().disabled(!store.settings.enabled)
                Toggle("Equalizer", isOn: $store.settings.enabled).toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            .padding(.top, 24)
            ToneEditor(tone: store.profile.tone, foundation: store.profile.foundation, live: store.liveDSP, selected: $selected) {
                store.profile.tone = $0
            }
            .opacity(store.settings.enabled && store.listening == .normal ? 1 : 0.35)
            .padding(.top, 8)
            presetRow.padding(.top, 12)
            HeadphoneSection(catalog: store.catalog).padding(.top, 24)
            HStack(spacing: 8) {
                Text("Personal curve")
                Spacer()
                if store.profile.personal != nil { Button("Remove") { store.profile.personal = nil }.controlSize(.small) }
                Button(store.profile.personal == nil ? "Tune" : "Tune again", action: store.startTasting)
                    .disabled(!store.apps.contains(where: \.isPlaying))
                    .controlSize(.small)
            }
            .padding(.top, store.expanded == .headphones ? 24 : 8)
        }
    }

    private var presetRow: some View {
        HStack(spacing: 8) {
            if naming {
                TextField("Preset name", text: $newName).textFieldStyle(.roundedBorder).onSubmit(commitName)
                    .focused($nameFocused).task { nameFocused = true }
                Button("Save", action: commitName).disabled(newName.allSatisfy(\.isWhitespace))
                Button("Cancel") { naming = false }
            } else {
                PresetMenu(tone: store.profile.tone, onImport: { selected = nil; store.importPreset() }) { store.profile.tone = $0; selected = nil }.frame(maxWidth: .infinity)
                Button("Save as…") { newName = store.profile.tone.name; naming = true }
                AddBandButton(tone: store.profile.tone, selected: $selected) { store.profile.tone = $0 }
            }
        }
        .controlSize(.small)
    }

    private func commitName() {
        guard !newName.allSatisfy(\.isWhitespace) else { return }
        store.savePreset(as: newName)
        naming = false
    }

    private var footer: some View {
        HStack {
            Toggle("Open at login", isOn: Binding(get: { store.launchAtLogin }, set: store.setLaunchAtLogin)).toggleStyle(.checkbox)
            Spacer()
            if let update = store.update { Link("Get \(update)", destination: UpdateCheck.page).font(.callout) }
            Button(store.expanded == .shortcuts ? "Done" : "Shortcuts") { store.expanded = store.expanded == .shortcuts ? nil : .shortcuts }
            Button("Quit") { NSApp.terminate(nil) }
        }
        .controlSize(.small)
    }
}

/// Plays the untouched sound, equally loud, for as long as it is held.
struct CompareButton: View {
    @EnvironmentObject var store: Store
    @Environment(\.isEnabled) private var isEnabled
    private var isHeld: Bool { store.listening == .original }

    var body: some View {
        Text("Original")
            .font(.caption)
            .foregroundStyle(isHeld ? Color.white : isEnabled ? Color.primary : Color.secondary)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(isHeld ? Color.mark : Color.primary.opacity(0.1)))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if isEnabled { store.listening = .original } }
                .onEnded { _ in store.listening = .normal })
            .help("Hold to hear the original")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { store.listening = isHeld ? .normal : .original }
    }
}
