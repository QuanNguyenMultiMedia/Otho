import SwiftUI
import TonalCore

/// Draggable tone curve over a tuner scale. Handles sit on the summed curve; dragging one makes the curve pass through
/// the pointer, and the selected band's needle reads its frequency off the scale.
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

    /// The scale under the curve, and the decibels beside it.
    private let scaleHeight: CGFloat = 24, gutter: CGFloat = 24

    var body: some View {
        GeometryReader { geo in
            let size = CGSize(width: geo.size.width - gutter, height: geo.size.height - scaleHeight), range = range
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in drawScale(ctx, size, range) }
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
                        for ear in foundation.isEmpty ? [] : ears(foundation) {
                            ctx.stroke(path(Curve.heard(foundation, in: ear), size, range), with: .color(.print.opacity(0.5)), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
                        }
                        drawCurve(ctx, size, range)
                    }
                    ForEach(tone.bands) { band in handle(band, size, range) }
                }
                .frame(width: size.width, height: size.height)
            }
        }
    }

    private func handle(_ band: Band, _ size: CGSize, _ range: Double) -> some View {
        let isSel = band.id == selected
        let level = tone.bands.firstIndex { $0.id == band.id }.map { Curve.level(band: $0, in: tone.bands) } ?? 0
        let center = CGPoint(x: x(band.frequency, size.width), y: y(level, size.height, range))
        return Circle()
            .fill(isSel ? Color.signal : Color.print)
            .overlay(Circle().strokeBorder(Color.glass, lineWidth: 2))
            .frame(width: isSel ? 15 : 11, height: isSel ? 15 : 11)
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

    /// The live output, as fine lines rising from the scale.
    private func drawSpectrum(_ ctx: GraphicsContext, _ size: CGSize, _ levels: [Double]) {
        guard levels.contains(where: { $0 > 0.01 }) else { return }
        let step = size.width / CGFloat(levels.count - 1)
        var lines = Path()
        for (i, level) in levels.enumerated() where level > 0.01 {
            lines.move(to: CGPoint(x: CGFloat(i) * step, y: size.height))
            lines.addLine(to: CGPoint(x: CGFloat(i) * step, y: size.height * (1 - level)))
        }
        ctx.stroke(lines, with: .color(.print.opacity(0.24)), lineWidth: 1.5)
    }

    private func drawScale(_ ctx: GraphicsContext, _ size: CGSize, _ range: Double) {
        for (db, label) in [(6.0, "+6"), (0, "0"), (-6, "−6")] {
            let line = y(db, size.height, range)
            var rule = Path()
            rule.move(to: CGPoint(x: 0, y: line))
            rule.addLine(to: CGPoint(x: size.width, y: line))
            ctx.stroke(rule, with: .color(.print.opacity(db == 0 ? 0.32 : 0.1)), lineWidth: 1)
            ctx.draw(Text(label).font(.plate(10)).foregroundColor(.print.opacity(0.62)), at: CGPoint(x: size.width + gutter, y: line), anchor: .trailing)
        }
        var fine = Path(), main = Path()
        for decade in [10.0, 100, 1000, 10000] {
            for n in 1...9 {
                let freq = decade * Double(n)
                guard freq >= minF, freq <= maxF else { continue }
                let isMain = [1, 2, 5].contains(n), px = min(max(x(freq, size.width), 0.5), size.width - 0.5)
                let tick = { (p: inout Path) in
                    p.move(to: CGPoint(x: px, y: size.height + 1))
                    p.addLine(to: CGPoint(x: px, y: size.height + (isMain ? 8 : 5)))
                }
                isMain ? tick(&main) : tick(&fine)
                guard isMain else { continue }
                let label = freq < 1000 ? "\(Int(freq))" : "\(Int(freq / 1000))k"
                ctx.draw(Text(label).font(.plate(10)).foregroundColor(.print.opacity(0.8)), at: CGPoint(x: px, y: size.height + 11),
                         anchor: freq == minF ? .topLeading : .top)
            }
        }
        ctx.stroke(fine, with: .color(.print.opacity(0.4)), lineWidth: 1)
        ctx.stroke(main, with: .color(.print.opacity(0.9)), lineWidth: 1)
        if let i = tone.bands.firstIndex(where: { $0.id == selected }) {
            let px = x(tone.bands[i].frequency, size.width)
            var needle = Path()
            needle.move(to: CGPoint(x: px, y: y(Curve.level(band: i, in: tone.bands), size.height, range)))
            needle.addLine(to: CGPoint(x: px, y: size.height + 8))
            ctx.stroke(needle, with: .color(.signal), lineWidth: 1.5)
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
            ctx.stroke(line, with: .color(.signal), style: StrokeStyle(lineWidth: 2, lineJoin: .round, dash: ear == .right ? [5, 4] : []))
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
            let text = ctx.resolve(Text(name).font(.plate(11, .bold)).foregroundColor(.signal))
            let h = text.measure(in: size).height
            // Outside the pair, or inside when that would leave the plot.
            let above = mine < other ? mine > h + 10 : mine > size.height - h - 10
            // Beside the needle, which can stand right here.
            ctx.draw(text, at: CGPoint(x: px + 10, y: mine + (above ? -4 : 4)), anchor: above ? .bottomLeading : .topLeading)
        }
    }
}

struct BandControls: View {
    let tone: Preset
    let band: Band
    @Binding var selected: UUID?
    let onChange: (Preset) -> Void

    private static let shapes: [(FilterKind, String)] = [(.peak, "Bell"), (.lowShelf, "Low shelf"), (.highShelf, "High shelf"),
                                                         (.lowCut, "Low cut"), (.highCut, "High cut"), (.notch, "Notch")]
    private static let channels: [(Channel, String)] = [(.both, "Both ears"), (.left, "Left"), (.right, "Right")]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { numbers; shape }
    }

    private var shape: some View {
        HStack(spacing: 20) {
            choice("Shape", binding(\.kind), Self.shapes)
            choice("Channel", binding(\.channel), Self.channels)
            Spacer(minLength: 0)
            Button("Remove") {
                var p = tone
                p.bands.removeAll { $0.id == band.id }
                selected = nil
                onChange(p)
            }
            .buttonStyle(PrintStyle()).font(.plate(12, .medium)).foregroundStyle(Color.print.opacity(0.7)).accessibilityLabel("Remove band")
        }
    }

    private func choice<T: Hashable>(_ name: String, _ value: Binding<T>, _ all: [(T, String)]) -> some View {
        PrintMenu(title: all.first { $0.0 == value.wrappedValue }?.1 ?? "") {
            Picker(name, selection: value) { ForEach(all, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.inline).labelsHidden()
        }
        .fixedSize().accessibilityLabel(name).accessibilityValue(all.first { $0.0 == value.wrappedValue }?.1 ?? "")
    }

    private var numbers: some View {
        HStack(alignment: .firstTextBaseline, spacing: 20) {
            field("Hz", limited(\.frequency, 20...20000), format: .number.precision(.fractionLength(0)))
            if band.kind.hasGain { field("dB", limited(\.gain, -Preset.gainLimit...Preset.gainLimit), format: .number.precision(.fractionLength(1))) }
            field("Q", limited(\.q, 0.1...20), format: .number.precision(.fractionLength(2)))
        }
    }

    private func field(_ unit: String, _ value: Binding<Double>, format: FloatingPointFormatStyle<Double>) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            TextField(unit, value: value, format: TypedNumber(style: format, grouped: unit == "Hz")).font(.plate(20))
            Text(unit).font(.plate(11)).foregroundStyle(Color.print.opacity(0.62))
        }
        .ruled(.print.opacity(0.25))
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
            } label: { Image(systemName: "plus").font(.system(size: 14, weight: .medium)).frame(width: 28, height: 28) }
                .buttonStyle(PrintStyle()).help("Add band").accessibilityLabel("Add band")
        }
    }
}

/// The dial glass: the preset's name, the curve, and the numbers of the selected band.
struct ToneEditor: View {
    let tone: Preset
    var foundation: [Band] = []
    var live: DSP?
    var isDimmed = false
    var height: CGFloat = 190
    @Binding var selected: UUID?
    var onImport: (() -> Void)?
    /// Set while the preset is being named; the name turns into a field where it stands.
    var naming: Binding<Bool> = .constant(false)
    let onChange: (Preset) -> Void

    var body: some View {
        Glass {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    if naming.wrappedValue {
                        PresetName(tone: tone, isOpen: naming)
                    } else {
                        PresetMenu(tone: tone, onImport: onImport) { selected = nil; onChange($0) }
                        Spacer(minLength: 0)
                        AddBandButton(tone: tone, selected: $selected, onChange: onChange).padding(.trailing, -7)
                    }
                }
                .frame(minHeight: 32)
                CurveEditor(tone: tone, foundation: foundation, live: live, selected: $selected, onChange: onChange)
                    .frame(height: height).opacity(isDimmed ? 0.35 : 1).padding(.top, 8)
                if let band = tone.bands.first(where: { $0.id == selected }) {
                    BandControls(tone: tone, band: band, selected: $selected, onChange: onChange).padding(.top, 16).padding(.bottom, 4)
                }
            }
            .padding(.top, 10).padding(.bottom, 12)
        }
        .animation(.easeOut(duration: 0.2), value: selected)
    }
}

private struct PresetName: View {
    @EnvironmentObject var store: Store
    let tone: Preset
    @Binding var isOpen: Bool
    @State private var name = ""
    @FocusState private var isFocused: Bool

    private var isBlank: Bool { name.allSatisfy(\.isWhitespace) }

    var body: some View {
        HStack(spacing: 16) {
            TextField("Preset name", text: $name).font(.plate(22, .medium)).ruled(.signal).onSubmit(commit)
                .focused($isFocused).task { name = tone.name; isFocused = true }
            Button("Cancel") { isOpen = false }
            Button("Save", action: commit).disabled(isBlank)
        }
        .buttonStyle(PrintStyle()).font(.plate(12, .medium))
    }

    private func commit() {
        guard !isBlank else { return }
        store.savePreset(as: name)
        isOpen = false
    }
}

struct PresetMenu: View {
    @EnvironmentObject var store: Store
    let tone: Preset
    var onImport: (() -> Void)?
    let onPick: (Preset) -> Void

    var body: some View {
        PrintMenu(title: store.displayName(tone), font: .plate(22, .medium)) {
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
