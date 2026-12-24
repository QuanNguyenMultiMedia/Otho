import SwiftUI
import TonalCore

struct AppsList: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: Look.near) {
            MasterRow(volume: $store.profile.volume).padding(.bottom, 4)
            if store.apps.isEmpty { Text("Nothing is playing").foregroundStyle(Color.soft) }
            ForEach(store.apps) { AppRow(app: $0) }
            HStack(spacing: 32) {
                Toggle("Even loudness", isOn: $store.settings.levels)
                Toggle("Lower during calls", isOn: $store.settings.ducks)
            }
            .toggleStyle(DotSwitch())
            .padding(.top, Look.near)
        }
    }
}

/// The mixer's columns, shared by every row.
private enum Column {
    static let icon: CGFloat = 24, name: CGFloat = 92, percent: CGFloat = 36, curve: CGFloat = 26, gap: CGFloat = 10
}

/// The whole output's volume, over the apps that share it.
private struct MasterRow: View {
    @Binding var volume: Double

    var body: some View {
        HStack(spacing: Column.gap) {
            Text("Volume").font(.otho(15, bold: true)).frame(width: Column.icon + Column.gap + Column.name, alignment: .leading).accessibilityHidden(true)
            Fader(name: "Master volume", value: $volume, dot: 20).help("Master volume, up to 200%")
            Text(volume, format: .percent.precision(.fractionLength(0))).font(.otho(24, bold: true)).fixedSize()
                .frame(width: Column.percent + Column.gap + Column.curve, alignment: .trailing)
                .onTapGesture(count: 2) { volume = 1 }.accessibilityHidden(true)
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
        VStack(spacing: Look.near) {
            HStack(spacing: Column.gap) {
                if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: Column.icon, height: Column.icon) }
                Text(app.name).font(.otho(13)).lineLimit(1).frame(width: Column.name, alignment: .leading).help(app.name)
                    .foregroundStyle(app.isPlaying ? Color.ink : Color.soft)
                Fader(name: "\(app.name) volume", value: volume)
                Text(settings.volume, format: .percent.precision(.fractionLength(0)))
                    .font(.otho(12)).foregroundStyle(Color.soft).frame(width: Column.percent, alignment: .trailing)
                    .onTapGesture(count: 2) { volume.wrappedValue = 1 }
                Button { store.expanded = isOpen ? nil : .app(app.key) } label: {
                    Group {
                        if isOpen {
                            Image(systemName: "chevron.up").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.ink)
                        } else {
                            // The app's own curve in red, or a plain bell, hung lower as it only rises.
                            ResponseMark(bands: settings.tone?.bands ?? [Band(kind: .peak, frequency: 630, gain: 12, q: 0.5)], range: 12,
                                         color: settings.tone == nil ? .soft : .signal, line: settings.tone == nil ? 1.5 : 2, middle: settings.tone == nil ? 0.75 : 0.5, blur: settings.tone == nil ? 0 : 7)
                                .frame(height: 20)
                        }
                    }
                    .frame(width: Column.curve, height: Column.icon)
                }
                .buttonStyle(Press())
                .help("Equalizer")
                .accessibilityLabel("\(app.name) equalizer")
            }
            if isOpen {
                ToneEditor(tone: settings.tone ?? .flat, height: 168, selected: $selected) { p in store.setApp(app.key) { $0.tone = p } }
                    .padding(.horizontal, -Look.inset)
                    .padding(.bottom, 20)
                    .transition(.scale(scale: 0.96, anchor: .topTrailing).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: isOpen)
    }
}
