import SwiftUI
import TonalCore

struct AppsList: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: Look.near) {
            MasterRow(volume: $store.profile.volume).padding(.bottom, Look.near)
            if store.apps.isEmpty { Text("Nothing is playing").foregroundStyle(Color.soft).transition(Motion.opening) }
            ForEach(store.apps) { AppRow(app: $0).transition(Motion.opening) }
        }
    }
}

/// The mixer's columns, shared by every row.
private enum Column {
    static let icon: CGFloat = 24, name: CGFloat = 100, percent: CGFloat = 36, curve: CGFloat = 28, gap: CGFloat = 12
}

/// The whole output's volume, over the apps that share it.
private struct MasterRow: View {
    @Binding var volume: Double

    var body: some View {
        VStack(alignment: .leading, spacing: Look.tight) {
            HStack(alignment: .firstTextBaseline) {
                Text("Volume")
                Spacer()
                Text(volume, format: .percent.precision(.fractionLength(0))).font(.otho(.display, bold: true))
                    .contentTransition(.numericText(value: volume)).onTapGesture(count: 2) { withAnimation(Motion.swing) { volume = 1 } }
            }
            .accessibilityHidden(true)
            Fader(name: "Master volume", value: $volume, dot: 24).help("Master volume, up to 200%")
        }
    }
}

/// One app: volume, and its own equalizer when open.
struct AppRow: View {
    @EnvironmentObject var store: Store
    let app: AudioApp
    @State private var selected: UUID?
    @State private var picking = false
    /// An app left at full volume only says so when asked.
    @State private var isOver = false

    private var isOpen: Bool { store.expanded == .app(app.key) }
    private var settings: AppSettings { store.appSettings(app.key) }
    private var volume: Binding<Double> { Binding(get: { settings.volume }, set: { v in store.setApp(app.key) { $0.volume = v } }) }

    var body: some View {
        VStack(spacing: Look.apart) {
            HStack(spacing: Column.gap) {
                if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: Column.icon, height: Column.icon) }
                Text(app.name).font(.otho(.body)).lineLimit(1).frame(width: Column.name, alignment: .leading).help(app.name)
                    .foregroundStyle(app.isPlaying ? Color.ink : Color.soft)
                Fader(name: "\(app.name) volume", value: volume)
                Text(settings.volume, format: .percent.precision(.fractionLength(0)))
                    .font(.otho(.small)).foregroundStyle(Color.soft).opacity(isOver || settings.volume != 1 ? 1 : 0).frame(width: Column.percent, alignment: .trailing)
                    .onTapGesture(count: 2) { withAnimation(Motion.swing) { volume.wrappedValue = 1 } }
                Button { store.expanded = isOpen ? nil : .app(app.key) } label: {
                    Group {
                        if isOpen {
                            Image(systemName: "chevron.up").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.ink)
                                .transition(.scale(scale: 0.5).combined(with: .opacity))
                        } else {
                            // The app's own curve in red, or a plain bell, hung lower as it only rises.
                            ResponseMark(bands: settings.tone?.bands ?? [Band(kind: .peak, frequency: 630, gain: 12, q: 0.5)], range: 12,
                                         color: settings.tone == nil ? (isOver ? .ink : .soft) : .signal, line: settings.tone == nil ? 1.5 : 2, middle: settings.tone == nil ? 0.75 : 0.5, blur: settings.tone == nil ? 0 : 7)
                                .frame(height: 20)
                        }
                    }
                    .frame(width: Column.curve, height: Column.icon)
                }
                .buttonStyle(Press())
                .help("Equalizer")
                .accessibilityLabel("\(app.name) equalizer")
            }
            .onHover { isOver = $0 }
            .animation(Motion.quick, value: isOver)
            .animation(Motion.quick, value: app.isPlaying)
            if isOpen {
                ToneEditor(tone: settings.tone ?? .flat, height: 168, selected: $selected.animation(Motion.reveal), picking: $picking.animation(Motion.reveal)) { p in store.setApp(app.key) { $0.tone = p } }
                    .padding(.horizontal, -Look.inset)
                    .padding(.bottom, Look.apart)
                    .transition(Motion.opening)
            }
        }
    }
}
