import SwiftUI
import TonalCore

struct AppsList: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.apps.isEmpty { Text("Nothing is playing").foregroundStyle(Color.inkSoft) }
            ForEach(store.apps) { AppRow(app: $0) }
            HStack(spacing: 32) {
                Toggle("Even loudness", isOn: $store.settings.levels)
                Toggle("Lower during calls", isOn: $store.settings.ducks)
            }
            .toggleStyle(SlideSwitch())
            .padding(.top, 14)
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
    private var volume: Binding<Double> { Binding(get: { settings.volume }, set: { v in store.setApp(app.key) { $0.volume = v } }) }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 24, height: 24) }
                Text(app.name).font(.plate(13, .medium)).lineLimit(1).frame(width: 96, alignment: .leading).help(app.name)
                    .foregroundStyle(app.isPlaying ? Color.ink : Color.inkSoft)
                Fader(name: "\(app.name) volume", value: volume)
                Text(settings.volume, format: .percent.precision(.fractionLength(0)))
                    .font(.plate(12)).foregroundStyle(Color.inkSoft).frame(width: 36, alignment: .trailing)
                    .onTapGesture(count: 2) { volume.wrappedValue = 1 }
                Button { store.expanded = isOpen ? nil : .app(app.key) } label: {
                    Image(systemName: isOpen ? "chevron.up" : "slider.vertical.3").font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(SmallRoundKey(isOn: settings.tone != nil))
                .help("Equalizer")
                .accessibilityLabel("\(app.name) equalizer")
            }
            if isOpen {
                ToneEditor(tone: settings.tone ?? .flat, height: 150, selected: $selected) { p in store.setApp(app.key) { $0.tone = p } }
                    .padding(.horizontal, Plate.glassInset - Plate.inset).padding(.bottom, 6)
                    .transition(.scale(scale: 0.96, anchor: .topTrailing).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: isOpen)
    }
}

private struct SmallRoundKey: ButtonStyle {
    let isOn: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(isOn ? Color.glass : Color.ink).frame(width: 24, height: 24)
            .background(KeySurface(shape: Circle(), isOn: isOn, isPressed: configuration.isPressed)).contentShape(Circle())
    }
}
