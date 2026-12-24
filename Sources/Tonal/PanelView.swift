import SwiftUI
import TonalCore

struct PanelView: View {
    @EnvironmentObject var store: Store
    @State var selected: UUID?
    @State var naming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            notices
            if case .tasting(let test, let side) = store.listening {
                TastingView(test: test, side: side)
            } else {
                ToneEditor(tone: store.profile.tone, foundation: store.profile.foundation, live: store.liveDSP,
                           isDimmed: !store.settings.enabled || store.listening != .normal, selected: $selected,
                           onImport: { selected = nil; store.importPreset() }, naming: $naming) { store.profile.tone = $0 }
                    .padding(.horizontal, Plate.glassInset)
                controls.padding(.horizontal, Plate.inset).padding(.top, 18)
            }
            SourceStrip().padding(.top, 20)
            AppsList().padding(.horizontal, Plate.inset).padding(.top, 20)
            Seam().padding(.top, 24)
            footer.padding(.horizontal, Plate.inset).padding(.vertical, 14)
        }
        .padding(.top, Plate.glassInset)
        .frame(width: Plate.width)
        .font(.plate(13)).foregroundStyle(Color.ink)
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

    @ViewBuilder private var notices: some View {
        if let error = store.error {
            notice(error, color: .alarm) { if store.faulted { Button("Restart", action: store.restartAudio) } }
        }
        if store.needsPermission {
            notice("Tonal needs permission to record system audio.", color: .ink) {
                Button("Open Settings") { NSWorkspace.shared.open(CapturePermission.settingsPage) }
            }
        }
    }

    private func notice(_ text: String, color: Color, @ViewBuilder action: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(text).font(.plate(12, .medium)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            action().buttonStyle(BarKeyStyle())
        }
        .padding(.horizontal, Plate.inset).padding(.top, 8).padding(.bottom, 14)
    }

    /// The keys and the volume knob.
    private var controls: some View {
        HStack(alignment: .bottom, spacing: 0) {
            HStack(spacing: 20) {
                Button("Equalizer") { store.settings.enabled.toggle() }
                    .buttonStyle(RoundKeyStyle(name: "Equalizer", isOn: store.settings.enabled && store.listening == .normal))
                    .accessibilityAddTraits(store.settings.enabled ? .isSelected : [])
                CompareButton().disabled(!store.settings.enabled)
                Button("Save as preset") { naming = true }.buttonStyle(RoundKeyStyle(name: "Save")).disabled(naming)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 6) {
                Text(store.profile.volume, format: .percent.precision(.fractionLength(0))).font(.plate(26, .light))
                    .onTapGesture(count: 2) { store.profile.volume = 1 }
                Text("Volume").font(.plate(11))
            }
            .fixedSize().accessibilityHidden(true)
            Knob(name: "Master volume", value: $store.profile.volume).padding(.leading, 14).help("Master volume, up to 200%")
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 20) {
                Text("Tonal").font(.plate(15, .bold))
                Spacer()
                if let update = store.update { Link("Get \(update)", destination: UpdateCheck.page).foregroundStyle(Color.ink).underline() }
                Button(store.expanded == .shortcuts ? "Done" : "Settings") { store.expanded = store.expanded == .shortcuts ? nil : .shortcuts }
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(PrintStyle()).font(.plate(12, .medium))
            if store.expanded == .shortcuts {
                ShortcutsSection().padding(.top, 20).padding(.bottom, 6).transition(.scale(scale: 0.96, anchor: .topTrailing).combined(with: .opacity))
            }
        }
    }
}

/// Plays the untouched sound, equally loud, for as long as it is held.
struct CompareButton: View {
    @EnvironmentObject var store: Store
    @Environment(\.isEnabled) private var isEnabled
    private var isHeld: Bool { store.listening == .original }

    var body: some View {
        RoundKey(name: "Original", isOn: isHeld, isPressed: isHeld)
            .opacity(isEnabled ? 1 : 0.4)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if isEnabled { store.listening = .original } }
                .onEnded { _ in store.listening = .normal })
            .help("Hold to hear the original")
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { store.listening = isHeld ? .normal : .original }
    }
}

/// What the sound goes to: the output, the headphones on it, and the ears. Each opens in place under the strip.
struct SourceStrip: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Seam()
            HStack(alignment: .top, spacing: 0) {
                cell("Output", store.outputName, .output).frame(maxWidth: .infinity)
                Seam(axis: .vertical)
                cell("Headphones", store.profile.correction?.name ?? "None", .headphones).frame(maxWidth: .infinity)
                Seam(axis: .vertical)
                personal.fixedSize(horizontal: true, vertical: false)
            }
            .fixedSize(horizontal: false, vertical: true)
            Seam()
            if store.expanded == .output {
                OutputSection().padding(.horizontal, Plate.inset).padding(.vertical, 18)
                    .transition(.scale(scale: 0.96, anchor: .topLeading).combined(with: .opacity))
                Seam()
            }
            if store.expanded == .headphones {
                HeadphoneSection(catalog: store.catalog).padding(.horizontal, Plate.inset).padding(.vertical, 18)
                    .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
                Seam()
            }
        }
    }

    private func cell(_ name: String, _ value: String, _ expansion: Expansion) -> some View {
        let isOpen = store.expanded == expansion
        return Button { store.expanded = isOpen ? nil : expansion } label: { face(name, value, chevron: isOpen ? "chevron.up" : "chevron.down") }
            .buttonStyle(PrintStyle()).help(value).accessibilityLabel("\(name): \(value)")
    }

    @ViewBuilder private var personal: some View {
        let canTune = store.apps.contains(where: \.isPlaying)
        if store.profile.personal == nil {
            Button(action: store.startTasting) { face("Personal curve", "Tune", chevron: nil) }
                .buttonStyle(PrintStyle()).disabled(!canTune || store.listening != .normal).accessibilityLabel("Tune personal curve")
        } else {
            Menu {
                Button("Tune again", action: store.startTasting).disabled(!canTune || store.listening != .normal)
                Button("Remove") { store.profile.personal = nil }
            } label: { face("Personal curve", "Tuned", chevron: "chevron.down") }
                .menuStyle(.button).buttonStyle(PrintStyle()).menuIndicator(.hidden)
        }
    }

    private func face(_ name: String, _ value: String, chevron: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(name).font(.plate(11)).foregroundStyle(Color.inkSoft)
                Spacer(minLength: 0)
                if let chevron { Image(systemName: chevron).font(.system(size: 8, weight: .bold)).foregroundStyle(Color.inkSoft).accessibilityHidden(true) }
            }
            Text(value).font(.plate(13, .medium)).foregroundStyle(Color.ink).lineLimit(1)
                .minimumScaleFactor(0.85).truncationMode(name == "Headphones" ? .middle : .tail)
        }
        .padding(.vertical, 12).padding(.leading, name == "Output" ? Plate.inset : 12).padding(.trailing, name == "Personal curve" ? Plate.inset : 10)
    }
}
