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
            }
            SourceStrip().padding(.horizontal, Look.inset).padding(.top, Look.apart)
            AppsList().padding(.horizontal, Look.inset).padding(.top, Look.apart)
            footer.padding(.horizontal, Look.inset).padding(.top, Look.apart).padding(.bottom, 20)
        }
        .padding(.top, 20)
        .frame(width: Look.width)
        .font(.otho(13)).foregroundStyle(Color.ink)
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
            notice("Otho needs permission to record system audio.", color: .ink) {
                Button("Open Settings") { NSWorkspace.shared.open(CapturePermission.settingsPage) }
            }
        }
    }

    private func notice(_ text: String, color: Color, @ViewBuilder action: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(text).font(.otho(12, bold: true)).lineSpacing(3).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            action().buttonStyle(Word(chosen: true)).fixedSize()
        }
        .padding(.horizontal, Look.inset).padding(.bottom, 24)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.expanded == .shortcuts {
                ShortcutsSection().padding(.bottom, 32).transition(.scale(scale: 0.96, anchor: .bottomTrailing).combined(with: .opacity))
            }
            HStack(alignment: .lastTextBaseline, spacing: 20) {
                Wordmark(height: 22)
                Spacer()
                if let update = store.update { Link("Get \(update)", destination: UpdateCheck.page).foregroundStyle(Color.signal).font(.otho(13, bold: true)) }
                Button(store.expanded == .shortcuts ? "Done" : "Settings") { store.expanded = store.expanded == .shortcuts ? nil : .shortcuts }
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(Word())
        }
    }
}

/// The head: puts the equalizer in the sound, and wears its earbud while it is.
struct EqualizerButton: View {
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motion: Animation? { reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.25) }

    var body: some View {
        let isHeard = store.settings.enabled && store.listening == .normal
        Button { withAnimation(motion) { store.settings.enabled.toggle() } } label: {
            Face(wearing: isHeard, skin: isHeard ? .signal : .off, ground: .ground).frame(height: 68)
                .keyframeAnimator(initialValue: 0.0, trigger: reduceMotion ? "" : store.profile.tone.name) { face, tilt in
                    face.rotationEffect(.degrees(tilt), anchor: .bottom)
                } keyframes: { _ in
                    SpringKeyframe(9, duration: 0.14)
                    SpringKeyframe(0, duration: 0.4, spring: .bouncy)
                }
        }
        .buttonStyle(Press()).help("Equalizer")
        .accessibilityLabel("Equalizer").accessibilityAddTraits(store.settings.enabled ? .isSelected : [])
    }
}

/// Plays the untouched sound, equally loud, for as long as it is held.
struct CompareButton: View {
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var isHeld: Bool { store.listening == .original }

    var body: some View {
        // The bold word holds the width, so nothing beside it moves.
        Text("Original").font(.otho(13, bold: true)).hidden()
            .overlay(alignment: .leading) { Text("Original").font(.otho(13, bold: isHeld)).foregroundStyle(isHeld ? Color.signal : Color.ink).fixedSize() }
            .contentShape(Rectangle().inset(by: -4))
            .opacity(store.settings.enabled ? 1 : 0.35)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !isHeld { listen(.original) } }
                .onEnded { _ in listen(.normal) })
            .help("Hold to hear the original")
            .accessibilityElement()
            .accessibilityLabel("Original")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { store.listening = isHeld ? .normal : .original }
            .disabled(!store.settings.enabled)
    }

    /// The sound changes at once; the head and the curve follow.
    private func listen(_ to: Listening) { withAnimation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.2)) { store.listening = to } }
}

/// What the sound goes to: the output, the headphones on it, and the ears. Each opens in place under the strip.
struct SourceStrip: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                cell("Output", store.outputName, .output).frame(maxWidth: .infinity, alignment: .leading)
                cell("Headphones", store.profile.correction?.name ?? "None", .headphones).frame(maxWidth: .infinity, alignment: .leading)
                personal.fixedSize()
            }
            if store.expanded == .output {
                OutputSection().padding(.top, 20).transition(.scale(scale: 0.96, anchor: .topLeading).combined(with: .opacity))
            }
            if store.expanded == .headphones {
                HeadphoneSection(catalog: store.catalog).padding(.top, 20).transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
            }
        }
    }

    private func cell(_ name: String, _ value: String, _ expansion: Expansion) -> some View {
        let isOpen = store.expanded == expansion
        return Button { store.expanded = isOpen ? nil : expansion } label: { face(name, value, chevron: isOpen ? "chevron.up" : "chevron.down") }
            .buttonStyle(Press()).help(value).accessibilityLabel("\(name): \(value)")
    }

    @ViewBuilder private var personal: some View {
        let canTune = store.apps.contains(where: \.isPlaying)
        if store.profile.personal == nil {
            Button(action: store.startTasting) { face("Personal curve", "Tune", chevron: nil) }
                .buttonStyle(Press()).disabled(!canTune || store.listening != .normal).accessibilityLabel("Tune personal curve")
        } else {
            Menu {
                Button("Tune again", action: store.startTasting).disabled(!canTune || store.listening != .normal)
                Button("Remove") { store.profile.personal = nil }
            } label: { face("Personal curve", "Tuned", chevron: "chevron.down") }
                .menuStyle(.button).buttonStyle(Press()).menuIndicator(.hidden)
        }
    }

    private func face(_ name: String, _ value: String, chevron: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(name).font(.otho(11)).foregroundStyle(Color.soft)
                if let chevron { Image(systemName: chevron).font(.system(size: 8, weight: .bold)).foregroundStyle(Color.soft).accessibilityHidden(true) }
            }
            Text(value).font(.otho(12, bold: true)).foregroundStyle(Color.ink).lineLimit(1)
                .minimumScaleFactor(0.9).truncationMode(name == "Headphones" ? .middle : .tail)
        }
    }
}
