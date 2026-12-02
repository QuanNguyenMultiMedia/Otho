import SwiftUI

@main
struct TonalApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    init() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: Watchdog.flag), i + 1 < args.count, let pid = pid_t(args[i + 1]) {
            Watchdog.run(guarding: pid)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView().environmentObject(delegate.store)
        } label: {
            Image(systemName: "slider.vertical.3")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor lazy var store = Store()
    private var termSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = store
        // `kill`/`pkill` send SIGTERM: route it through terminate so the output fades instead of cutting.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        termSource = source
        // `--snapshot <path>`: renders the panel to a PNG and quits (visual QA without the menu bar).
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MainActor.assumeIsolated { self.snapshot(to: args[i + 1]) } }
        }
    }

    @MainActor private func snapshot(to path: String) {
        let host = NSHostingView(rootView: PanelView().environmentObject(store))
        host.appearance = NSAppearance(named: .darkAqua)
        let window = NSWindow(contentRect: .init(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.appearance = host.appearance
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor(white: 0.16, alpha: 1).cgColor
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { exit(1) }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            exit(0)
        }
    }
    func applicationWillTerminate(_ notification: Notification) { MainActor.assumeIsolated { store.shutdown() } }
}

struct PanelView: View {
    @EnvironmentObject var store: Store
    @State private var selected: UUID?
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let error = store.error {
                HStack(alignment: .firstTextBaseline) {
                    Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    if store.faulted { Spacer(); Button("Restart", action: store.restartAudio).controlSize(.small) }
                }
                .padding(.top, 12)
            }
            eqHeader.padding(.top, 24)
            CurveEditor(selected: $selected)
                .frame(height: 140)
                .opacity(store.enabled ? 1 : 0.35)
                .padding(.top, 8)
            if let id = selected, let band = store.preset.bands.first(where: { $0.id == id }) {
                BandControls(band: band, selected: $selected).padding(.top, 8)
            }
            presetRow.padding(.top, 12)
            Divider().padding(.vertical, 24)
            AppsList()
            Divider().padding(.top, 24).padding(.bottom, 12)
            footer
        }
        .padding(16)
        .frame(width: 380)
        .animation(.easeOut(duration: 0.2), value: selected)
        .animation(.easeOut(duration: 0.2), value: naming)
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Tonal").font(.headline)
                Text(store.outputName).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "speaker.wave.2").foregroundStyle(.secondary)
            Slider(value: $store.master, in: 0...2).frame(width: 120).help("Master volume, up to 200%")
            Text("\(Int((store.master * 100).rounded()))%")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                .onTapGesture(count: 2) { store.master = 1 }
        }
    }

    private var eqHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Equalizer").font(.subheadline.weight(.semibold))
            Text("Preamp \(store.preset.preamp, format: .number.precision(.fractionLength(1))) dB")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Spacer()
            Toggle("Equalizer", isOn: $store.enabled).toggleStyle(.switch).controlSize(.mini).labelsHidden()
        }
    }

    private var presetRow: some View {
        HStack(spacing: 8) {
            if naming {
                TextField("Preset name", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(commitName)
                Button("Save", action: commitName).disabled(newName.isEmpty)
                Button("Cancel") { naming = false }
            } else {
                Menu(store.preset.name) {
                    Section("Built-in") {
                        ForEach(Preset.builtIn) { p in Button(p.name) { store.preset = p; selected = nil } }
                    }
                    if !store.userPresets.isEmpty {
                        Section("Saved") {
                            ForEach(store.userPresets) { p in Button(p.name) { store.preset = p; selected = nil } }
                        }
                    }
                    Divider()
                    Button("Import AutoEQ file…") { store.importAutoEQ(); selected = nil }
                }
                .frame(maxWidth: .infinity)
                Button("Save as…") { newName = store.preset.name.replacingOccurrences(of: " •", with: ""); naming = true }
                if store.preset.bands.count < DSP.maxBands {
                    Button {
                        if let b = store.addBand() { selected = b.id }
                    } label: { Image(systemName: "plus") }
                        .help("Add band")
                }
            }
        }
        .controlSize(.small)
    }

    private func commitName() {
        guard !newName.isEmpty else { return }
        store.saveCurrent(as: newName)
        naming = false
    }

    private var footer: some View {
        HStack {
            Toggle("Open at login", isOn: $store.launchAtLogin).toggleStyle(.checkbox)
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
        }
        .controlSize(.small)
    }
}

// MARK: - Curve

struct CurveEditor: View {
    @EnvironmentObject var store: Store
    @Binding var selected: UUID?
    private let minF = 20.0, maxF = 20000.0
    /// Vertical scale follows the preset: ±9 dB minimum, headroom of 3 dB over the largest band.
    private var range: Double { max(9, (store.preset.bands.map { abs($0.gain) }.max() ?? 0) + 3) }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                Canvas { ctx, size in
                    drawGrid(ctx, size)
                    drawCurve(ctx, size)
                }
                ForEach(store.preset.bands) { band in
                    let isSel = band.id == selected
                    Circle()
                        .fill(isSel ? Color.accentColor : Color.primary)
                        .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                        .frame(width: isSel ? 14 : 11, height: isSel ? 14 : 11)
                        .contentShape(Circle().inset(by: -6))
                        .position(x: x(band.frequency, size.width), y: y(band.gain, size.height))
                        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                            selected = band.id
                            var b = band
                            b.frequency = f(v.location.x, size.width).rounded()
                            b.gain = (g(v.location.y, size.height) * 10).rounded() / 10
                            store.updateBand(b)
                        })
                }
            }
        }
    }

    private func x(_ f: Double, _ w: CGFloat) -> CGFloat { w * log(f / minF) / log(maxF / minF) }
    private func f(_ x: CGFloat, _ w: CGFloat) -> Double { min(max(minF * pow(maxF / minF, Double(x / w)), minF), maxF) }
    private func y(_ g: Double, _ h: CGFloat) -> CGFloat { h / 2 - CGFloat(g / range) * h / 2 }
    private func g(_ y: CGFloat, _ h: CGFloat) -> Double { min(max(Double((h / 2 - y) / (h / 2)) * range, -range), range) }

    private func drawGrid(_ ctx: GraphicsContext, _ size: CGSize) {
        var grid = Path()
        for freq in [100.0, 1000, 10000] {
            grid.move(to: CGPoint(x: x(freq, size.width), y: 0))
            grid.addLine(to: CGPoint(x: x(freq, size.width), y: size.height))
        }
        for db in [-6.0, 6] {
            grid.move(to: CGPoint(x: 0, y: y(db, size.height)))
            grid.addLine(to: CGPoint(x: size.width, y: y(db, size.height)))
        }
        ctx.stroke(grid, with: .color(.secondary.opacity(0.15)), lineWidth: 1)
        var zero = Path()
        zero.move(to: CGPoint(x: 0, y: size.height / 2))
        zero.addLine(to: CGPoint(x: size.width, y: size.height / 2))
        ctx.stroke(zero, with: .color(.secondary.opacity(0.35)), lineWidth: 1)
        for (db, label) in [(6.0, "+6"), (0, "0"), (-6, "−6")] {
            ctx.draw(Text(label).font(.system(size: 9).monospacedDigit()).foregroundColor(.secondary),
                     at: CGPoint(x: 2, y: y(db, size.height) - 2), anchor: .bottomLeading)
        }
        for (freq, label) in [(100.0, "100"), (1000, "1k"), (10000, "10k")] {
            ctx.draw(Text(label).font(.system(size: 9)).foregroundColor(.secondary),
                     at: CGPoint(x: x(freq, size.width) + 3, y: size.height - 2), anchor: .bottomLeading)
        }
    }

    private func drawCurve(_ ctx: GraphicsContext, _ size: CGSize) {
        let sr = store.engine.sampleRate
        let filters = store.preset.bands.map { Biquad($0, sampleRate: sr) }
        var path = Path()
        let steps = Int(size.width / 2)
        for i in 0...steps {
            let px = CGFloat(i) / CGFloat(steps) * size.width
            let freq = f(px, size.width)
            let db = filters.reduce(0.0) { $0 + $1.response(at: freq, sampleRate: sr) }
            let pt = CGPoint(x: px, y: y(max(min(db, range), -range), size.height))
            i == 0 ? path.move(to: pt) : path.addLine(to: pt)
        }
        var fill = path
        fill.addLine(to: CGPoint(x: size.width, y: size.height / 2))
        fill.addLine(to: CGPoint(x: 0, y: size.height / 2))
        ctx.fill(fill, with: .color(.accentColor.opacity(0.18)))
        ctx.stroke(path, with: .color(.accentColor), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
    }
}

struct BandControls: View {
    @EnvironmentObject var store: Store
    let band: Band
    @Binding var selected: UUID?

    var body: some View {
        HStack(spacing: 8) {
            Picker("", selection: binding(\.kind)) {
                Text("Bell").tag(FilterKind.peak)
                Text("Low shelf").tag(FilterKind.lowShelf)
                Text("High shelf").tag(FilterKind.highShelf)
            }
            .labelsHidden().frame(width: 92)
            field("Hz", binding(\.frequency), format: .number.precision(.fractionLength(0)))
            field("dB", binding(\.gain), format: .number.precision(.fractionLength(1)))
            field("Q", binding(\.q), format: .number.precision(.fractionLength(2)))
            Spacer(minLength: 0)
            Button { store.removeBand(band.id); selected = nil } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).help("Remove band")
        }
        .controlSize(.small)
    }

    private func field(_ unit: String, _ value: Binding<Double>, format: FloatingPointFormatStyle<Double>) -> some View {
        HStack(spacing: 2) {
            TextField(unit, value: value, format: format).textFieldStyle(.roundedBorder).frame(width: 52)
            Text(unit).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func binding<T>(_ key: WritableKeyPath<Band, T>) -> Binding<T> {
        Binding(get: { band[keyPath: key] }, set: { var b = band; b[keyPath: key] = $0; store.updateBand(b) })
    }
}

// MARK: - Apps

struct AppsList: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Apps").font(.subheadline.weight(.semibold))
            if store.apps.isEmpty {
                Text("Nothing is playing").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(store.apps) { app in
                HStack(spacing: 8) {
                    if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
                    Text(app.name).lineLimit(1).frame(width: 96, alignment: .leading)
                        .foregroundStyle(app.isPlaying ? .primary : .secondary)
                    Slider(value: Binding(get: { store.volume(for: app.key) },
                                          set: { store.setVolume($0, for: app.key) }), in: 0...2)
                    Text("\(Int((store.volume(for: app.key) * 100).rounded()))%")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                        .onTapGesture(count: 2) { store.setVolume(1, for: app.key) }
                }
            }
        }
    }
}
