import SwiftUI
import TonalCore

/// The draggable tone curve, a solid form standing on the untouched level. Dots sit on the summed curve; dragging one
/// makes the curve pass through the pointer.
struct CurveEditor: View {
    let tone: Preset
    /// Correction and personal bands under the tone curve, drawn as a thin line.
    var foundation: [Band] = []
    /// Live output behind the curve.
    var live: DSP?
    /// Out of the sound: the form loses its colour.
    var isDimmed = false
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
                        drawCurve(ctx, size, range)
                        for ear in foundation.isEmpty ? [] : ears(foundation) {
                            ctx.stroke(path(Curve.heard(foundation, in: ear), size, range), with: .color(.ink.opacity(0.5)), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
                        }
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
            .fill(isSel ? Color.ground : Color.ink)
            .overlay(Circle().strokeBorder(Color.ink, lineWidth: 3))
            .frame(width: isSel ? 20 : 9, height: isSel ? 20 : 9)
            .contentShape(Circle().inset(by: isSel ? -2 : -8))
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

    /// The live output, as fine lines rising from the bottom.
    private func drawSpectrum(_ ctx: GraphicsContext, _ size: CGSize, _ levels: [Double]) {
        guard levels.contains(where: { $0 > 0.01 }) else { return }
        let step = size.width / CGFloat(levels.count - 1)
        var lines = Path()
        for (i, level) in levels.enumerated() where level > 0.01 {
            lines.move(to: CGPoint(x: CGFloat(i) * step, y: size.height))
            lines.addLine(to: CGPoint(x: CGFloat(i) * step, y: size.height * (1 - level)))
        }
        ctx.stroke(lines, with: .color(.off.opacity(0.5)), lineWidth: 1.5)
    }

    private func drawScale(_ ctx: GraphicsContext, _ size: CGSize, _ range: Double) {
        for (db, label) in [(6.0, "+6"), (0, "0"), (-6, "−6")] {
            let line = y(db, size.height, range)
            if db != 0 { ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: line)); $0.addLine(to: CGPoint(x: size.width, y: line)) }, with: .color(.off.opacity(0.6)), lineWidth: 1) }
            ctx.draw(Text(label).font(.otho(10)).foregroundColor(.soft), at: CGPoint(x: size.width + gutter, y: line), anchor: .trailing)
        }
        for freq in [20.0, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000] {
            ctx.draw(Text(freq < 1000 ? "\(Int(freq))" : "\(Int(freq / 1000))k").font(.otho(10)).foregroundColor(.soft),
                     at: CGPoint(x: x(freq, size.width), y: size.height + scaleHeight), anchor: freq == minF ? .bottomLeading : .bottom)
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
        let zero = y(0, size.height, range)
        var form = path(Curve.heard(tone.bands, in: .left), size, range)
        form.addLine(to: CGPoint(x: size.width, y: zero))
        form.addLine(to: CGPoint(x: 0, y: zero))
        form.closeSubpath()
        ctx.fill(form, with: .color(isDimmed ? .off : .signal))
        ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: zero)); $0.addLine(to: CGPoint(x: size.width, y: zero)) }, with: .color(.ink), lineWidth: 1)
        // The right ear as a line over the left ear's form.
        guard ears(tone.bands).count == 2 else { return }
        ctx.stroke(path(Curve.heard(tone.bands, in: .right), size, range), with: .color(.ink), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        drawEarNames(ctx, size, range)
    }

    /// One curve, or one per ear when the bands differ between them.
    private func ears(_ bands: [Band]) -> [Channel] { Curve.isSplit(bands) ? [.left, .right] : [.left] }

    /// Names each ear's curve where the two are furthest apart.
    private func drawEarNames(_ ctx: GraphicsContext, _ size: CGSize, _ range: Double) {
        let points = stride(from: size.width * 0.05, through: size.width * 0.95, by: 4).map { px in
            (px, [Channel.left, .right].map { y(Curve.response(Curve.heard(tone.bands, in: $0), at: f(px, size.width)), size.height, range) })
        }
        guard let (px, ys) = points.max(by: { abs($0.1[0] - $0.1[1]) < abs($1.1[0] - $1.1[1]) }), abs(ys[0] - ys[1]) > 2 else { return }
        let zero = y(0, size.height, range), h = ctx.resolve(Text("L").font(.otho(11, bold: true))).measure(in: size).height
        for (name, mine, other) in [("L", ys[0], ys[1]), ("R", ys[1], ys[0])] {
            // Outside the pair, or inside when that would leave the plot.
            let above = mine < other ? mine > h + 10 : mine > size.height - h - 10
            // On the form its own red would vanish.
            let middle = mine + (above ? -1 : 1) * (h / 2 + 4), onForm = middle > min(zero, ys[0]) && middle < max(zero, ys[0])
            let text = Text(name).font(.otho(11, bold: true)).foregroundColor(onForm ? .ground : name == "L" ? .signal : .ink)
            // Beside the dot, which can stand right here.
            ctx.draw(text, at: CGPoint(x: px + 12, y: mine + (above ? -4 : 4)), anchor: above ? .bottomLeading : .topLeading)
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
        VStack(alignment: .leading, spacing: 16) { numbers; shape }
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
            .buttonStyle(Word()).accessibilityLabel("Remove band")
        }
    }

    private func choice<T: Hashable>(_ name: String, _ value: Binding<T>, _ all: [(T, String)]) -> some View {
        ChoiceMenu(title: all.first { $0.0 == value.wrappedValue }?.1 ?? "") {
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
            TextField(unit, value: value, format: TypedNumber(style: format, grouped: unit == "Hz")).font(.otho(20))
            Text(unit).font(.otho(12)).foregroundStyle(Color.soft)
        }
        .ruled(.off)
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
            } label: {
                Path { $0.move(to: .init(x: 8, y: 0)); $0.addLine(to: .init(x: 8, y: 16)); $0.move(to: .init(x: 0, y: 8)); $0.addLine(to: .init(x: 16, y: 8)) }
                    .stroke(Color.ink, lineWidth: 1.5).frame(width: 16, height: 16).frame(width: 28, height: 28, alignment: .trailing)
            }
                .buttonStyle(Press()).help("Add band").accessibilityLabel("Add band")
        }
    }
}

/// The preset's name, the curve, and the numbers of the selected band.
struct ToneEditor: View {
    let tone: Preset
    var foundation: [Band] = []
    var live: DSP?
    var isDimmed = false
    var height: CGFloat = 200
    @Binding var selected: UUID?
    var onImport: (() -> Void)?
    /// Set for the master curve, which adds its head and words. True while the preset is being named; the name turns
    /// into a field where it stands.
    var naming: Binding<Bool>?
    let onChange: (Preset) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                if let naming {
                    EqualizerButton()
                    if naming.wrappedValue { PresetName(tone: tone, isOpen: naming) } else { title(naming) }
                } else {
                    menu
                }
                if naming?.wrappedValue != true {
                    Spacer(minLength: 0)
                    AddBandButton(tone: tone, selected: $selected, onChange: onChange)
                }
            }
            CurveEditor(tone: tone, foundation: foundation, live: live, isDimmed: isDimmed, selected: $selected, onChange: onChange)
                .frame(height: height).padding(.top, Look.near)
            if let band = tone.bands.first(where: { $0.id == selected }) {
                BandControls(tone: tone, band: band, selected: $selected, onChange: onChange).padding(.top, 20)
            }
        }
        .animation(.easeOut(duration: 0.2), value: selected)
    }

    private func title(_ naming: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: Look.tight) {
            menu
            HStack(spacing: 20) {
                CompareButton()
                Button("Save") { naming.wrappedValue = true }.buttonStyle(Word()).accessibilityLabel("Save as preset")
            }
        }
    }

    private var menu: some View {
        PresetMenu(tone: tone, size: naming == nil ? 15 : 20, onImport: onImport) { selected = nil; onChange($0) }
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
        VStack(alignment: .leading, spacing: Look.tight) {
            TextField("Preset name", text: $name).font(.otho(20, bold: true)).ruled(.ink).onSubmit(commit)
                .focused($isFocused).task { name = tone.name; isFocused = true }
            HStack(spacing: 20) {
                Button("Save", action: commit).buttonStyle(Word(chosen: true)).disabled(isBlank)
                Button("Cancel") { isOpen = false }.buttonStyle(Word())
            }
        }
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
    let size: CGFloat
    var onImport: (() -> Void)?
    let onPick: (Preset) -> Void

    var body: some View {
        ChoiceMenu(title: store.displayName(tone), font: .otho(size, bold: true)) {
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
