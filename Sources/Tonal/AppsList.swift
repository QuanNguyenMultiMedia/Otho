import SwiftUI
import TonalCore

struct AppsList: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Apps").font(.subheadline.weight(.semibold))
            if store.apps.isEmpty {
                Text("Nothing is playing").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(store.apps) { AppRow(app: $0) }
            VStack(spacing: 8) {
                option("Even loudness", $store.settings.levels)
                option("Lower during calls", $store.settings.ducks)
            }
            .padding(.top, 8)
        }
    }

    private func option(_ name: String, _ value: Binding<Bool>) -> some View {
        HStack {
            Text(name)
            Spacer()
            Toggle(name, isOn: value).toggleStyle(.switch).controlSize(.mini).labelsHidden()
        }
    }
}

/// One app: volume, and its own equalizer when open.
struct AppRow: View {
    @EnvironmentObject var store: Store
    let app: AudioApp
    @State private var selected: UUID?

    private var isOpen: Bool { store.expanded == .app(app.key) }
    private var settings: AppSettings { store.appSettings(app.key) }
    private var tone: Preset { settings.tone ?? .flat }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
                Text(app.name).lineLimit(1).frame(width: 108, alignment: .leading).help(app.name)
                    .foregroundStyle(app.isPlaying ? .primary : .secondary)
                Slider(value: Binding(get: { settings.volume }, set: { v in store.setApp(app.key) { $0.volume = v } }), in: 0...2)
                    .accessibilityLabel("\(app.name) volume")
                Text(settings.volume, format: .percent.precision(.fractionLength(0)))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                    .onTapGesture(count: 2) { store.setApp(app.key) { $0.volume = 1 } }
                Button { store.expanded = isOpen ? nil : .app(app.key) } label: {
                    Image(systemName: isOpen ? "chevron.up" : "slider.vertical.3")
                        .foregroundStyle(settings.tone != nil ? Color.mark : .secondary)
                        .frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Equalizer")
                .accessibilityLabel("\(app.name) equalizer")
            }
            if isOpen {
                ToneEditor(tone: tone, selected: $selected) { p in store.setApp(app.key) { $0.tone = p } }
                HStack(spacing: 8) {
                    PresetMenu(tone: tone) { p in store.setApp(app.key) { $0.tone = p }; selected = nil }
                    AddBandButton(tone: tone, selected: $selected) { p in store.setApp(app.key) { $0.tone = p } }
                }
                    .controlSize(.small).padding(.bottom, 8)
            }
        }
        .animation(.easeOut(duration: 0.2), value: isOpen)
    }
}
