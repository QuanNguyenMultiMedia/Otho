import SwiftUI
import TonalCore

/// Otho Microphone in the list. Which microphone it listens to is said where it can be changed.
struct MicrophoneRow: View {
    @EnvironmentObject var store: Store

    private var microphone: Microphone { store.microphone }
    private var isOpen: Bool { store.expanded == .microphone || store.expanded == .voice }
    private var value: String { !microphone.isInstalled ? "Not set up" : microphone.problem != nil ? "Off" : microphone.source == nil ? "None" : "On" }

    var body: some View {
        Button { store.expanded = isOpen ? nil : .microphone } label: { RowLabel(icon: .microphone, name: "Microphone", value: value, end: .opens(isOpen)) }
            .buttonStyle(Press()).help(microphone.source?.name ?? value).accessibilityLabel("Microphone: \(value)")
    }
}

/// Otho Microphone's part of the panel, opened from its row.
struct MicrophoneSection: View {
    @EnvironmentObject var store: Store
    @State private var selected: UUID?
    @State private var picking = false

    private var microphone: Microphone { store.microphone }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            problem
            if microphone.isInstalled { controls } else { setUp }
        }
    }

    @ViewBuilder private var problem: some View {
        if let problem = microphone.problem {
            HStack(alignment: .firstTextBaseline, spacing: Look.near) {
                Text(problem.text).font(.otho(.body, bold: true)).lineSpacing(4).foregroundStyle(Color.alarm).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let page = problem.page { Button("Open Settings", action: page.open).buttonStyle(Word(chosen: true)).fixedSize() }
            }
            .padding(.bottom, Look.near).transition(Motion.opening)
        }
    }

    private var setUp: some View {
        HStack(alignment: .firstTextBaseline, spacing: Look.near) {
            Text("Takes echo and noise out of your voice in calls.").lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(microphone.isChanging ? "Setting up" : "Set up", action: microphone.install)
                .buttonStyle(Word(chosen: true)).fixedSize().disabled(microphone.isChanging)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 0) {
            // It isn't there to be picked while something is wrong.
            if microphone.problem == nil { Text("In your call app, pick Otho Microphone.").foregroundStyle(Color.soft).padding(.bottom, Look.near).transition(Motion.opening) }
            ForEach(microphone.devices) { device in
                let isCurrent = device == microphone.source
                Button { store.settings.microphone.device = device.uid } label: {
                    Text(device.name).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, Look.tight)
                }
                .buttonStyle(Word(chosen: isCurrent)).accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
            VStack(alignment: .leading, spacing: Look.near) {
                Toggle("Remove speaker sound", isOn: $store.settings.microphone.removesSpeakers)
                Toggle("Remove noise and room echo", isOn: $store.settings.microphone.isolates)
                Toggle("Keep my voice at one level", isOn: $store.settings.microphone.levels)
                equalizer
            }
            .toggleStyle(DotSwitch()).padding(.top, Look.apart)
            if store.expanded == .voice {
                ToneEditor(tone: tone, live: microphone.live, height: 168, selected: $selected.animation(Motion.reveal), picking: $picking.animation(Motion.reveal)) { store.settings.microphone.tone = $0 }
                    .padding(.horizontal, -Look.inset).padding(.top, Look.apart).transition(Motion.opening)
            }
            HStack(spacing: Look.apart) {
                if microphone.isOutdated { Button("Update", action: microphone.install).buttonStyle(Word(chosen: true)) }
                Button("Remove Otho Microphone", action: microphone.remove).buttonStyle(Word(quiet: true))
            }
            .disabled(microphone.isChanging).padding(.top, Look.apart)
        }
    }

    private var tone: Preset { store.settings.microphone.tone }

    private var equalizer: some View {
        let isOpen = store.expanded == .voice
        return Button { store.expanded = isOpen ? .microphone : .voice } label: {
            HStack(spacing: Look.tight) {
                Text("Equalizer")
                Spacer(minLength: Look.tight)
                Text(tone.name).foregroundStyle(Color.soft).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Color.soft)
                    .rotationEffect(.degrees(isOpen ? 180 : 0)).accessibilityHidden(true)
            }
            .frame(height: 20)
        }
        .buttonStyle(Press()).accessibilityLabel("Microphone equalizer: \(tone.name)")
    }
}
