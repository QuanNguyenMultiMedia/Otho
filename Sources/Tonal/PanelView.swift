import SwiftUI
import TonalCore

struct PanelView: View {
    @EnvironmentObject var store: Store
    @State var selected: UUID?
    @State var naming = false
    var isAdding = false
    /// The tip that was just made, until its thanks are put away.
    @State var thanked: Int?
    /// The first time the panel shows after Otho starts.
    var isFirst = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !store.settings.isWelcomed {
                WelcomeSection(done: welcome).padding(.top, Look.apart).frame(width: Look.sound).transition(Motion.opening)
            } else {
                HStack(alignment: .top, spacing: 0) {
                    soundPane.frame(width: Look.sound)
                    sidePane.frame(width: Look.side)
                }
            }
        }
        .font(.otho(.body)).foregroundStyle(Color.ink)
        .animation(Motion.swing, value: heard)
        .animation(Motion.reveal, value: room)
        .onChange(of: store.outputUID) { withAnimation(Motion.reveal) { selected = nil; naming = false } }
        .background { undoKeys }
        .splash(isOn: store.settings.isWelcomed ? store.settings.enabled && store.listening == .normal : !store.needsPermission, plays: isFirst)
    }

    /// What is heard: the output, its sound and the curve.
    private var soundPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            notices
            if case .tasting(let test, let side) = store.listening {
                TastingView(test: test, side: side).zIndex(1).transition(.opacity.animation(.easeOut(duration: 0.15)))
            } else {
                ToneEditor(tone: store.profile.tone, foundation: store.profile.foundation, live: store.liveDSP,
                           isDimmed: !store.settings.enabled || store.listening != .normal, selected: $selected.animation(Motion.reveal), picking: picking,
                           onImport: { withAnimation(Motion.reveal) { selected = nil }; store.importPreset() }, naming: $naming, onPick: store.pick, isAdding: isAdding) { store.shape($0) }
                    // Whole until the test covers it, and there again under the test, so the head they share never dims.
                    .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.linear(duration: 0.01).delay(0.15))))
            }
        }
        .padding(.vertical, Look.apart)
    }

    /// What plays, what it plays on, and Otho itself, with a line between them.
    private var sidePane: some View {
        VStack(alignment: .leading, spacing: Look.apart * 0.75) {
            AppsList()
            Rule()
            DeviceList()
            Rule()
            footer
        }
        .padding(.horizontal, Look.inset).padding(.vertical, Look.apart)
    }

    private var picking: Binding<Bool> {
        Binding(get: { store.expanded == .sounds }, set: { store.expanded = $0 ? .sounds : nil })
    }

    /// What the curve and the head stand for besides the bands being edited, whoever changes it.
    private var heard: [AnyHashable?] {
        [store.settings.enabled, store.listening == .normal, store.outputUID, store.profile.tone.name, store.profile.correction?.name, store.profile.personal == nil]
    }

    /// What opens, closes, comes or goes in the panel.
    private struct Room: Equatable {
        let naming: Bool, isTasting: Bool, needsPermission: Bool, isWelcomed: Bool, asksDonation: Bool, unsure: Int?, thanked: Int?
        let expanded: Expansion?, error: Problem?, update: String?, apps: [String], presets: [String]
        let microphones: [String], microphoneProblem: Problem?, hasMicrophone: Bool, isMicrophoneOn: Bool, isOutdated: Bool
    }

    private var room: Room {
        var isTasting = false
        if case .tasting = store.listening { isTasting = true }
        return Room(naming: naming, isTasting: isTasting, needsPermission: store.needsPermission, isWelcomed: store.settings.isWelcomed,
                    asksDonation: asksDonation, unsure: store.settings.donationAsk.unsure, thanked: thanked, expanded: store.expanded, error: store.error,
                    update: store.update, apps: store.apps.map(\.key), presets: store.settings.presets.map(\.name),
                    microphones: store.microphone.devices.map(\.uid), microphoneProblem: store.microphone.problem, hasMicrophone: store.microphone.isInstalled, isMicrophoneOn: store.microphone.isOn, isOutdated: store.microphone.isOutdated)
    }

    /// ⌘Z and ⇧⌘Z for the curve; text fields keep theirs.
    private var undoKeys: some View {
        Group {
            Button("Undo") { withAnimation(Motion.swing, store.undo) }.keyboardShortcut("z", modifiers: .command)
            Button("Redo") { withAnimation(Motion.swing, store.redo) }.keyboardShortcut("z", modifiers: [.command, .shift])
        }
        .disabled(naming || store.expanded == .headphones || store.expanded == .voice || store.listening != .normal)
        .opacity(0).accessibilityHidden(true)
    }

    /// Never over something that needs fixing.
    private var asksDonation: Bool { store.settings.donationAsk.isDue && store.error == nil && !store.needsPermission }

    @ViewBuilder private var notices: some View {
        if let thanked {
            // Up to the panel's top edge.
            Thanks(line: "Your $\(thanked) keeps Otho free.", margin: Look.inset) { self.thanked = nil }
                .padding(.horizontal, Look.inset).padding(.top, -Look.apart).padding(.bottom, Look.apart).transition(Motion.opening)
        } else if let unsure = store.settings.donationAsk.unsure {
            notice("Did your $\(unsure) tip go through?", color: .ink) {
                Button("Yes") { store.settings.donationAsk.confirm(); thanked = unsure }
                Button("No") { store.settings.donationAsk.forget() }.buttonStyle(Word(quiet: true))
            }
        } else if asksDonation {
            tips(close: ("No thanks", { store.settings.donationAsk.answer() }))
                .padding(.horizontal, Look.inset).padding(.bottom, Look.far).transition(Motion.opening)
        }
        if let error = store.error {
            notice(error.text, color: .alarm) {
                if store.faulted { Button("Restart", action: store.restartAudio) }
                if error == .unusableOutput { Button("Try again", action: store.retryRoute) }
                if let page = error.page { Button("Open Settings", action: page.open) }
            }
        }
        if store.needsPermission {
            notice("Otho needs permission to record system audio.", color: .ink) {
                Button("Open Settings", action: SettingsPage.systemAudio.open)
            }
        }
    }

    /// The sounds are open when the panel first shows, as the first thing to do is to pick one.
    private func welcome() {
        withAnimation(Motion.reveal) { store.settings.isWelcomed = true; store.expanded = .sounds }
    }

    private func tips(close: (String, () -> Void)? = nil) -> some View {
        let given = store.settings.donationAsk.given
        return TipSection(title: given > 0 ? "Thank you" : "Otho is free", line: given > 0 ? "You have tipped $\(given)." : TipSection.purpose,
                          options: Donations.options, give: { option in
            store.settings.donationAsk.leave(for: Int(option.amount))
            if store.expanded == .tips { store.expanded = nil }
            Donations.open(option)
        }, close: close)
    }

    private func notice(_ text: String, color: Color, @ViewBuilder action: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Look.near) {
            Text(text).font(.otho(.body, bold: true)).lineSpacing(4).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            action().buttonStyle(Word(chosen: true)).fixedSize()
        }
        .padding(.horizontal, Look.inset).padding(.bottom, Look.apart)
        .transition(Motion.opening)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.expanded == .shortcuts {
                SettingsSection().padding(.bottom, Look.far).transition(Motion.opening)
            }
            if store.expanded == .tips {
                tips(close: ("Close", { store.expanded = nil })).padding(.bottom, Look.far).transition(Motion.opening)
            }
            if let update = store.update {
                Link(destination: UpdateCheck.page) { IconWord(.download, "Get \(update)") }.foregroundStyle(Color.signal).font(.otho(.body, bold: true)).padding(.bottom, Look.near)
            }
            HStack(spacing: Look.near) {
                Wordmark(height: 22)
                Spacer(minLength: 0)
                // The names stay; the one that is open stands out, and closes when it is clicked again.
                Button { store.expanded = store.expanded == .shortcuts ? nil : .shortcuts } label: { IconWord(.settings, "Settings") }
                    .buttonStyle(Word(quiet: store.expanded != .shortcuts)).accessibilityAddTraits(store.expanded == .shortcuts ? .isSelected : [])
                Button {
                    store.expanded = store.expanded == .tips ? nil : .tips
                    // Otho's own question at the top is the same one.
                    if asksDonation { store.settings.donationAsk.answer() }
                } label: { IconWord(.heart, "Donate") }
                .buttonStyle(Word(quiet: store.expanded != .tips)).accessibilityAddTraits(store.expanded == .tips ? .isSelected : [])
                Button { NSApp.terminate(nil) } label: { IconWord(.power, "Quit") }
            }
            .buttonStyle(Word(quiet: true))
        }
    }
}

/// The head: puts the equalizer in the sound, and wears its earbud while it is.
struct EqualizerButton: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let isHeard = store.settings.enabled && store.listening == .normal
        Button { store.settings.enabled.toggle() } label: {
            Face(wearing: isHeard, isHeard: isHeard, ground: .ground).frame(height: Face.size).nods(at: store.profile.tone.name).isHead()
        }
        .buttonStyle(Press()).help("Equalizer")
        .accessibilityLabel("Equalizer").accessibilityAddTraits(store.settings.enabled ? .isSelected : [])
    }
}

/// Plays the untouched sound, equally loud, for as long as it is held.
struct CompareButton: View {
    @EnvironmentObject var store: Store
    private var isHeld: Bool { store.listening == .original }

    var body: some View {
        // The bold word holds the width, so nothing beside it moves.
        IconWord(.compare, "Original").font(.otho(.body, bold: true)).hidden()
            .overlay(alignment: .leading) { IconWord(.compare, "Original").font(.otho(.body, bold: isHeld)).foregroundStyle(isHeld ? Color.signal : Color.soft).fixedSize() }
            .contentShape(Rectangle().inset(by: -4))
            .opacity(store.settings.enabled ? 1 : 0.35)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !isHeld { store.listening = .original } }
                .onEnded { _ in store.listening = .normal })
            .help("Hold to hear without EQ")
            .accessibilityElement()
            .accessibilityLabel("Original")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { store.listening = isHeld ? .normal : .original }
            .disabled(!store.settings.enabled)
    }
}

/// What is set once and then left alone: the headphones, the ears and the microphone. Each opens under its own row.
struct DeviceList: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: Look.near) {
            row(.headphones, "Headphones", store.profile.correction?.name ?? "None", .headphones)
            if store.expanded == .headphones {
                HeadphoneSection(catalog: store.catalog).padding(.vertical, Look.near).transition(Motion.opening)
            }
            personal
            MicrophoneRow()
            if store.expanded == .microphone || store.expanded == .voice {
                MicrophoneSection().padding(.vertical, Look.near).transition(Motion.opening)
            }
        }
    }

    private func row(_ icon: Icon, _ name: String, _ value: String, _ expansion: Expansion) -> some View {
        let isOpen = store.expanded == expansion
        return Button { store.expanded = isOpen ? nil : expansion } label: { RowLabel(icon: icon, name: name, value: value, end: .opens(isOpen)) }
            .buttonStyle(Press()).help(value).accessibilityLabel("\(name): \(value)")
    }

    @ViewBuilder private var personal: some View {
        let canTune = store.apps.contains(where: \.isPlaying)
        if store.profile.personal == nil {
            Button(action: store.startTasting) { RowLabel(icon: .ear, name: "Personal curve", value: "Tune", end: .leads) }
                .buttonStyle(Press()).disabled(!canTune || store.listening != .normal).accessibilityLabel("Tune personal curve")
        } else {
            Menu {
                Button("Tune again", action: store.startTasting).disabled(!canTune || store.listening != .normal)
                Button("Remove") { store.profile.personal = nil }
            } label: { RowLabel(icon: .ear, name: "Personal curve", value: "Tuned", end: .opens(false)) }
                .menuStyle(.button).buttonStyle(Press()).menuIndicator(.hidden)
        }
    }
}

/// One line of the side pane: an icon, a name, and what it is set to.
struct RowLabel: View {
    enum End: Equatable {
        /// More opens under the row.
        case opens(Bool)
        /// It starts something elsewhere.
        case leads
    }

    let icon: Icon, name: String, value: String, end: End

    private var turn: Double { switch end { case .opens(let isOpen): isOpen ? 180 : 0; case .leads: -90 } }

    var body: some View {
        HStack(spacing: Column.gap) {
            IconView(icon: icon).frame(width: Column.icon)
            Text(name).fixedSize()
            Spacer(minLength: 0)
            Text(value).foregroundStyle(Color.soft).lineLimit(1).truncationMode(.middle).contentTransition(.opacity)
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.soft)
                .rotationEffect(.degrees(turn)).frame(width: Column.end).accessibilityHidden(true)
        }
        .font(.otho(.body)).foregroundStyle(Color.ink).frame(height: Column.icon).contentShape(Rectangle())
    }
}
