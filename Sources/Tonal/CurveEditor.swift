import SwiftUI
import TonalCore

/// Draggable tone curve. Handles sit on the summed curve; dragging one makes the curve pass through the pointer.
struct CurveEditor: View {
    let tone: Preset
    /// Correction and personal bands under the tone curve, drawn as a thin line.
    var foundation: [Band] = []
    /// Live output behind the curve.
    var live: DSP?
    @Binding var selected: UUID?
    let onChange: (Preset) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var analyzer = SpectrumAnalyzer()
    @State private var drag: Drag?

    /// Taken at mouse down. The scale is held so it doesn't run away from the pointer; travel is measured on the screen
    /// because selecting a band resizes the window, which shifts the gesture's own coordinates.
    private struct Drag {
        let range: Double
        let handle: CGPoint
        let pointer: CGPoint
    }

    private var pointer: CGPoint? { NSApp.currentEvent?.cgEvent?.location }

    private let minF = 20.0, maxF = 20000.0
    private var range: Double {
        if let drag { return drag.range }
        let peak = (tone.bands + foundation).map { band in
            [Channel.left, .right].map { ear in
                max(abs(Curve.response(Curve.heard(notchless(tone.bands), in: ear), at: band.frequency)),
                    abs(Curve.response(Curve.heard(notchless(foundation), in: ear), at: band.frequency)))
            }.max() ?? 0
        }.max() ?? 0
        // Below a steep cut the curve has no floor; it runs off the bottom instead of flattening the rest.
        return min(max(9, peak + 3), Preset.gainLimit + 3)
    }

    private func notchless(_ bands: [Band]) -> [Band] { bands.filter { $0.kind != .notch } }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size, range = range
            ZStack {
                if let live, !reduceMotion {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { time in
                        Canvas { ctx, size in
                            drawSpectrum(ctx, size, analyzer.update(from: live.spectrum, sampleRate: live.sampleRate,
                                                                    at: time.date.timeIntervalSinceReferenceDate))
                        }
                    }
                }
                Canvas { ctx, size in
                    drawGrid(ctx, size, range)
                    if !foundation.isEmpty {
                        for ear in ears(foundation) {
                            ctx.stroke(path(Curve.heard(foundation, in: ear), size, range), with: .color(.secondary), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
                        }
                    }
                    drawCurve(ctx, size, range)
                }
                ForEach(tone.bands) { band in handle(band, size, range) }
            }
        }
    }

    private func handle(_ band: Band, _ size: CGSize, _ range: Double) -> some View {
        let isSel = band.id == selected
        let level = tone.bands.firstIndex { $0.id == band.id }.map { Curve.level(band: $0, in: tone.bands) } ?? 0
        let center = CGPoint(x: x(band.frequency, size.width), y: y(level, size.height, range))
        return Circle()
            .fill(isSel ? Color.mark : Color.primary)
            .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
            .frame(width: isSel ? 14 : 11, height: isSel ? 14 : 11)
            .contentShape(Circle().inset(by: -6))
            .position(center)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    selected = band.id
                    guard let pointer else { return }
                    guard let drag else { drag = Drag(range: range, handle: center, pointer: pointer); return }
                    let dx = pointer.x - drag.pointer.x, dy = pointer.y - drag.pointer.y
                    guard hypot(dx, dy) > 1 else { return }
                    move(band.id, to: f(drag.handle.x + dx, size.width).rounded(), level: g(drag.handle.y + dy, size.height, drag.range))
                }
                .onEnded { _ in drag = nil })
            .accessibilityElement()
            .accessibilityLabel(Text("\(band.frequency, format: .number.precision(.fractionLength(0))) Hz"))
            .accessibilityValue(Text("\(level, format: .number.precision(.fractionLength(1))) dB"))
            .accessibilityAdjustableAction { move(band.id, to: band.frequency, level: level + ($0 == .increment ? 1 : -1)) }
    }

    private func move(_ id: UUID, to frequency: Double, level: Double) {
        guard let i = tone.bands.firstIndex(where: { $0.id == id }) else { return }
        var p = tone
        p.bands[i].frequency = frequency
        p.bands[i] = Curve.fit(band: i, in: p.bands, to: level)
        p.bands[i].gain = (p.bands[i].gain * 10).rounded() / 10
        p.bands[i].q = (p.bands[i].q * 100).rounded() / 100
        onChange(p)
    }

    private func x(_ f: Double, _ w: CGFloat) -> CGFloat { w * log(f / minF) / log(maxF / minF) }
    private func f(_ x: CGFloat, _ w: CGFloat) -> Double { min(max(minF * pow(maxF / minF, Double(x / w)), minF), maxF) }
    private func y(_ g: Double, _ h: CGFloat, _ range: Double) -> CGFloat { h / 2 - CGFloat(min(max(g / range, -1), 1)) * h / 2 }
    private func g(_ y: CGFloat, _ h: CGFloat, _ range: Double) -> Double { min(max(Double((h / 2 - y) / (h / 2)) * range, -range), range) }

    private func drawSpectrum(_ ctx: GraphicsContext, _ size: CGSize, _ levels: [Double]) {
        guard levels.contains(where: { $0 > 0.01 }) else { return }
        let step = size.width / CGFloat(levels.count - 1)
        let points = levels.enumerated().map { CGPoint(x: CGFloat($0) * step, y: size.height * (1 - $1)) }
        var p = Path()
        p.move(to: CGPoint(x: 0, y: size.height))
        p.addLine(to: points[0])
        for (a, b) in zip(points, points.dropFirst()) {
            p.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
        }
        p.addLine(to: points[points.count - 1])
        p.addLine(to: CGPoint(x: size.width, y: size.height))
        ctx.fill(p, with: .color(.primary.opacity(0.13)))
    }

    private func drawGrid(_ ctx: GraphicsContext, _ size: CGSize, _ range: Double) {
        var grid = Path()
        for freq in [100.0, 1000, 10000] {
            grid.move(to: CGPoint(x: x(freq, size.width), y: 0))
            grid.addLine(to: CGPoint(x: x(freq, size.width), y: size.height))
        }
        for db in [-6.0, 6] {
            grid.move(to: CGPoint(x: 0, y: y(db, size.height, range)))
            grid.addLine(to: CGPoint(x: size.width, y: y(db, size.height, range)))
        }
        ctx.stroke(grid, with: .color(.secondary.opacity(0.15)), lineWidth: 1)
        var zero = Path()
        zero.move(to: CGPoint(x: 0, y: size.height / 2))
        zero.addLine(to: CGPoint(x: size.width, y: size.height / 2))
        ctx.stroke(zero, with: .color(.secondary.opacity(0.35)), lineWidth: 1)
        for (db, label) in [(6.0, "+6"), (0, "0"), (-6, "−6")] {
            let text = ctx.resolve(Text(label).font(.system(size: 9).monospacedDigit()).foregroundColor(.secondary))
            let box = text.measure(in: size), line = y(db, size.height, range)
            // Above its line at the left edge, or the first edge or grid line where no curve runs through it.
            let corners = ([2, size.width - 2 - box.width] + [100.0, 1000, 10000].map { x($0, size.width) + 3 }).map {
                CGRect(origin: CGPoint(x: $0, y: line - 2 - box.height), size: box)
            }
            let free = corners.first { corner in
                !(ears(tone.bands).map { Curve.heard(tone.bands, in: $0) } + [foundation]).contains { bands in
                    stride(from: corner.minX, through: corner.maxX, by: 4).contains { px in
                        let at = y(Curve.response(bands, at: f(px, size.width)), size.height, range)
                        return at > corner.minY - 2 && at < corner.maxY + 2
                    }
                }
            }
            ctx.draw(text, in: free ?? corners[0])
        }
        for (freq, label) in [(100.0, "100"), (1000, "1k"), (10000, "10k")] {
            ctx.draw(Text(label).font(.system(size: 9)).foregroundColor(.secondary),
                     at: CGPoint(x: x(freq, size.width) + 3, y: size.height - 2), anchor: .bottomLeading)
        }
    }

    private func path(_ bands: [Band], _ size: CGSize, _ range: Double) -> Path {
        let filters = bands.map { Biquad($0, sampleRate: Curve.referenceRate) }
        var path = Path()
        let steps = max(Int(size.width / 2), 1)
        for i in 0...steps {
            let px = CGFloat(i) / CGFloat(steps) * size.width
            let db = filters.reduce(0.0) { $0 + $1.response(at: f(px, size.width), sampleRate: Curve.referenceRate) }
            let pt = CGPoint(x: px, y: y(db, size.height, range))
            i == 0 ? path.move(to: pt) : path.addLine(to: pt)
        }
        return path
    }

    private func drawCurve(_ ctx: GraphicsContext, _ size: CGSize, _ range: Double) {
        let ears = ears(tone.bands)
        for ear in ears {
            let line = path(Curve.heard(tone.bands, in: ear), size, range)
            var fill = line
            fill.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            fill.addLine(to: CGPoint(x: 0, y: size.height / 2))
            ctx.fill(fill, with: .color(.mark.opacity(0.18 / Double(ears.count))))
            ctx.stroke(line, with: .color(.mark), style: StrokeStyle(lineWidth: 2, lineJoin: .round, dash: ear == .right ? [5, 4] : []))
        }
        if ears.count == 2 { drawEarNames(ctx, size, range) }
    }

    /// One curve, or one per ear when the bands differ between them.
    private func ears(_ bands: [Band]) -> [Channel] { Curve.isSplit(bands) ? [.left, .right] : [.left] }

    /// Names each ear's curve where the two are furthest apart.
    private func drawEarNames(_ ctx: GraphicsContext, _ size: CGSize, _ range: Double) {
        let points = stride(from: size.width * 0.05, through: size.width * 0.95, by: 4).map { px in
            (px, [Channel.left, .right].map { y(Curve.response(Curve.heard(tone.bands, in: $0), at: f(px, size.width)), size.height, range) })
        }
        guard let (px, ys) = points.max(by: { abs($0.1[0] - $0.1[1]) < abs($1.1[0] - $1.1[1]) }), abs(ys[0] - ys[1]) > 2 else { return }
        for (name, mine, other) in [("L", ys[0], ys[1]), ("R", ys[1], ys[0])] {
            let text = ctx.resolve(Text(name).font(.system(size: 10, weight: .semibold)).foregroundColor(.mark))
            let h = text.measure(in: size).height
            // Outside the pair, or inside when that would leave the plot.
            let above = mine < other ? mine > h + 10 : mine > size.height - h - 10
            ctx.draw(text, at: CGPoint(x: px, y: mine + (above ? -9 : 9)), anchor: above ? .bottom : .top)
        }
    }
}

struct BandControls: View {
    let tone: Preset
    let band: Band
    @Binding var selected: UUID?
    let onChange: (Preset) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { shape; numbers }.controlSize(.small)
    }

    private var shape: some View {
        HStack(spacing: 8) {
            Picker("Shape", selection: binding(\.kind)) {
                Text("Bell").tag(FilterKind.peak)
                Text("Low shelf").tag(FilterKind.lowShelf)
                Text("High shelf").tag(FilterKind.highShelf)
                Text("Low cut").tag(FilterKind.lowCut)
                Text("High cut").tag(FilterKind.highCut)
                Text("Notch").tag(FilterKind.notch)
            }
            .labelsHidden().fixedSize()
            Picker("Channel", selection: binding(\.channel)) {
                Text("Both ears").tag(Channel.both)
                Text("Left").tag(Channel.left)
                Text("Right").tag(Channel.right)
            }
            .labelsHidden().fixedSize()
            Spacer(minLength: 0)
            Button {
                var p = tone
                p.bands.removeAll { $0.id == band.id }
                selected = nil
                onChange(p)
            } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).help("Remove band")
        }
    }

    private var numbers: some View {
        HStack(spacing: 12) {
            field("Hz", limited(\.frequency, 20...20000), format: .number.precision(.fractionLength(0)))
            if band.kind.hasGain { field("dB", limited(\.gain, -Preset.gainLimit...Preset.gainLimit), format: .number.precision(.fractionLength(1))) }
            field("Q", limited(\.q, 0.1...20), format: .number.precision(.fractionLength(2)))
        }
    }

    private func field(_ unit: String, _ value: Binding<Double>, format: FloatingPointFormatStyle<Double>) -> some View {
        HStack(spacing: 2) {
            TextField(unit, value: value, format: TypedNumber(style: format, grouped: unit == "Hz")).textFieldStyle(.roundedBorder).frame(width: 52)
            Text(unit).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func binding<T>(_ key: WritableKeyPath<Band, T>) -> Binding<T> {
        Binding(get: { band[keyPath: key] }, set: { value in
            guard let i = tone.bands.firstIndex(where: { $0.id == band.id }) else { return }
            var p = tone
            p.bands[i][keyPath: key] = value
            onChange(p)
        })
    }

    private func limited(_ key: WritableKeyPath<Band, Double>, _ range: ClosedRange<Double>) -> Binding<Double> {
        let raw = binding(key)
        return Binding(get: { raw.wrappedValue }, set: { raw.wrappedValue = min(max($0, range.lowerBound), range.upperBound) })
    }
}

/// Shown the way the Mac writes numbers, read whichever way they are typed.
private struct TypedNumber: ParseableFormatStyle {
    let style: FloatingPointFormatStyle<Double>
    let grouped: Bool

    struct Strategy: ParseStrategy {
        let grouped: Bool
        func parse(_ text: String) throws -> Double {
            guard let value = NumberEntry.parse(text, grouped: grouped) else { throw CocoaError(.formatting) }
            return value
        }
    }

    var parseStrategy: Strategy { Strategy(grouped: grouped) }
    func format(_ value: Double) -> String { style.format(value) }
}

struct AddBandButton: View {
    let tone: Preset
    @Binding var selected: UUID?
    let onChange: (Preset) -> Void

    var body: some View {
        if tone.bands.count < Preset.maxBands {
            Button {
                let band = Band(kind: .peak, frequency: Curve.openFrequency(among: tone.bands), gain: 0, q: 1)
                var p = tone
                p.bands.append(band)
                onChange(p)
                selected = band.id
            } label: { Image(systemName: "plus") }
                .help("Add band").accessibilityLabel("Add band")
        }
    }
}

/// Curve plus the fields of the selected band.
struct ToneEditor: View {
    let tone: Preset
    var foundation: [Band] = []
    var live: DSP?
    @Binding var selected: UUID?
    let onChange: (Preset) -> Void

    var body: some View {
        VStack(spacing: 8) {
            CurveEditor(tone: tone, foundation: foundation, live: live, selected: $selected, onChange: onChange).frame(height: 140)
            if let band = tone.bands.first(where: { $0.id == selected }) {
                BandControls(tone: tone, band: band, selected: $selected, onChange: onChange)
            }
        }
        .animation(.easeOut(duration: 0.2), value: selected)
    }
}

struct PresetMenu: View {
    @EnvironmentObject var store: Store
    let tone: Preset
    var onImport: (() -> Void)?
    let onPick: (Preset) -> Void

    var body: some View {
        Menu(store.displayName(tone)) {
            Section("Built-in") { ForEach(Preset.builtIn) { p in Button(p.name) { onPick(p) } } }
            if !store.settings.presets.isEmpty {
                Section("Saved") { ForEach(store.settings.presets) { p in Button(p.name) { onPick(p) } } }
            }
            if store.settings.presets.contains(where: { $0.name == tone.name }) {
                Button("Delete “\(tone.name)”") { store.deletePreset(tone.name) }
            }
            if let onImport { Button("Import file…", action: onImport) }
            Button("Export…") { store.exportPreset(tone) }
        }
    }
}
