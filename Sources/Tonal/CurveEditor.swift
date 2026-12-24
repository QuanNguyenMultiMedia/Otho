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
    @State private var hovered: UUID?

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

    /// The names of the frequencies stand under the curve.
    private let scaleHeight: CGFloat = 24

    var body: some View {
        GeometryReader { geo in
            let size = CGSize(width: geo.size.width, height: geo.size.height - scaleHeight), range = range
            ZStack(alignment: .topLeading) {
                if let live, !reduceMotion {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { time in
                        Canvas { ctx, size in
                            drawSpectrum(ctx, size, analyzer.update(from: live.spectrum, sampleRate: live.sampleRate,
                                                                    at: time.date.timeIntervalSinceReferenceDate))
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .allowsHitTesting(false)
                }
                CurvePlot(curves: curves(size, range), hasFoundation: !foundation.isEmpty, isSplit: Curve.isSplit(tone.bands),
                          isFoundationSplit: Curve.isSplit(foundation))
                    .frame(width: size.width, height: size.height)
                ForEach([100.0, 1000, 10000], id: \.self) { freq in
                    Text(freq < 1000 ? "\(Int(freq))" : "\(Int(freq / 1000))k").font(.otho(.small)).foregroundStyle(Color.soft)
                        .position(x: x(freq, size.width), y: size.height + scaleHeight - 6).accessibilityHidden(true)
                }
                // By place, so the dots glide to where the next sound has them.
                ForEach(Array(tone.bands.enumerated()), id: \.offset) { _, band in handle(band, size, range) }
            }
        }
    }

    /// Everything the plot draws, as one list of numbers it can move between two sounds.
    private func curves(_ size: CGSize, _ range: Double) -> Samples {
        let places = (0..<CurvePlot.count).map { place in
            let along = (size.width * CGFloat(place) / CGFloat(CurvePlot.count - 1) - Look.inset) / (size.width - 2 * Look.inset)
            // Past what can be heard as well, so the form runs off the panel in its own shape.
            return min(minF * pow(maxF / minF, Double(along)), Curve.referenceRate * 0.49)
        }
        func levels(_ bands: [Band], _ ear: Channel) -> [Double] {
            let filters = Curve.heard(bands, in: ear).map { Biquad($0, sampleRate: Curve.referenceRate) }
            return places.map { place in filters.reduce(0) { $0 + $1.response(at: place, sampleRate: Curve.referenceRate) } }
        }
        return Samples(values: levels(tone.bands, .left) + levels(tone.bands, .right) + levels(foundation, .left) + levels(foundation, .right)
            + [range, isDimmed ? 0 : 1])
    }

    private func handle(_ band: Band, _ size: CGSize, _ range: Double) -> some View {
        let isSel = band.id == selected
        let level = tone.bands.firstIndex { $0.id == band.id }.map { Curve.level(band: $0, in: tone.bands) } ?? 0
        let center = CGPoint(x: x(band.frequency, size.width), y: y(level, size.height, range))
        return Circle()
            .fill(isSel ? Color.ground : Color.ink)
            .overlay(Circle().strokeBorder(Color.ink, lineWidth: 3))
            .frame(width: isSel ? 22 : 10, height: isSel ? 22 : 10)
            .scaleEffect(hovered == band.id && !isSel ? 1.5 : 1)
            .animation(.spring(duration: 0.2, bounce: 0.4), value: hovered)
            .contentShape(Circle().inset(by: isSel ? -2 : -8))
            .onHover { hovered = $0 ? band.id : hovered == band.id ? nil : hovered }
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

    // What can be heard keeps to the panel's margins; the form runs on to its edges.
    private func x(_ f: Double, _ w: CGFloat) -> CGFloat { Look.inset + (w - 2 * Look.inset) * log(f / minF) / log(maxF / minF) }
    private func f(_ x: CGFloat, _ w: CGFloat) -> Double { min(max(minF * pow(maxF / minF, Double((x - Look.inset) / (w - 2 * Look.inset))), minF), maxF) }
    private func y(_ g: Double, _ h: CGFloat, _ range: Double) -> CGFloat { h / 2 - CGFloat(min(max(g / range, -1), 1)) * h / 2 }
    private func g(_ y: CGFloat, _ h: CGFloat, _ range: Double) -> Double { min(max(Double((h / 2 - y) / (h / 2)) * range, -range), range) }

    /// The live output, a second form standing on the same line, behind the curve.
    private func drawSpectrum(_ ctx: GraphicsContext, _ size: CGSize, _ levels: [Double]) {
        guard levels.count > 2, levels.contains(where: { $0 > 0.01 }) else { return }
        let last = levels.count - 1, zero = size.height / 2
        let points = levels.indices.map { i in
            let level = (levels[max(i - 1, 0)] + 2 * levels[i] + levels[min(i + 1, last)]) / 4
            return CGPoint(x: Look.inset + (size.width - 2 * Look.inset) * CGFloat(i) / CGFloat(last), y: zero * (1 - level))
        }
        var form = Path()
        form.move(to: CGPoint(x: 0, y: zero))
        form.addLine(to: CGPoint(x: 0, y: points[0].y))
        form.addLine(to: points[0])
        for (a, b) in zip(points, points.dropFirst()) { form.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a) }
        form.addLine(to: points[last])
        form.addLine(to: CGPoint(x: size.width, y: points[last].y))
        form.addLine(to: CGPoint(x: size.width, y: zero))
        form.closeSubpath()
        ctx.fill(form, with: .color(.ink.opacity(0.06)))
    }
}

/// Numbers that can be animated together.
struct Samples: VectorArithmetic {
    var values: [Double] = []

    static let zero = Samples()
    static func + (a: Samples, b: Samples) -> Samples { merge(a, b, +) }
    static func - (a: Samples, b: Samples) -> Samples { merge(a, b, -) }
    mutating func scale(by factor: Double) { for i in values.indices { values[i] *= factor } }
    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }

    private static func merge(_ a: Samples, _ b: Samples, _ join: (Double, Double) -> Double) -> Samples {
        Samples(values: (0..<max(a.values.count, b.values.count)).map { i in
            join(i < a.values.count ? a.values[i] : 0, i < b.values.count ? b.values[i] : 0)
        })
    }
}

/// The curve as a solid form standing on the untouched level. Lines and names that cross it change to the ground's colour.
private struct CurvePlot: View, Animatable {
    /// Points across each curve.
    static let count = 201

    /// Tone left and right, foundation left and right, then the scale and how far the sound is in.
    var curves: Samples
    let hasFoundation: Bool, isSplit: Bool, isFoundationSplit: Bool

    nonisolated var animatableData: Samples {
        get { curves }
        set { curves = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            let n = Self.count, range = curves.values[4 * n], heard = min(max(curves.values[4 * n + 1], 0), 1), zero = size.height / 2
            let y = { (db: Double) in zero - CGFloat(min(max(db / range, -1), 1)) * zero }
            func points(_ curve: Int) -> [CGPoint] {
                (0..<n).map { CGPoint(x: size.width * CGFloat($0) / CGFloat(n - 1), y: y(curves.values[curve * n + $0])) }
            }
            let left = points(0)
            let form = Path { path in
                path.move(to: CGPoint(x: 0, y: zero))
                left.forEach { path.addLine(to: $0) }
                path.addLine(to: CGPoint(x: size.width, y: zero))
                path.closeSubpath()
            }
            let base = Path { $0.move(to: CGPoint(x: 0, y: zero)); $0.addLine(to: CGPoint(x: size.width, y: zero)) }
            var on = ctx
            on.clip(to: form)
            ctx.fill(form, with: .color(Color.off.mix(with: .signal, by: heard)))
            /// Once for the field and once, in the ground's colour, for the part on the form.
            func both(_ color: Color, _ draw: (GraphicsContext, Color) -> Void) { draw(ctx, color); draw(on, .ground) }

            for db in [6.0, -6] {
                both(.soft) { ctx, color in
                    ctx.draw(Text(db > 0 ? "+6" : "−6").font(.otho(.small)).foregroundColor(color), at: CGPoint(x: size.width - Look.inset / 2, y: y(db)))
                }
            }
            if hasFoundation {
                for curve in isFoundationSplit ? [2, 3] : [2] {
                    let line = Path { $0.addLines(points(curve)) }
                    both(.soft) { ctx, color in ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1, lineJoin: .round)) }
                }
            }
            ctx.stroke(base, with: .color(.ink), lineWidth: 1)
            // The right ear as a line over the left ear's form.
            guard isSplit else { return }
            let right = points(1)
            ctx.stroke(Path { $0.addLines(right) }, with: .color(.ink), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            drawEarNames(size, zero, left, right, both)
        }
    }

    /// Names each ear's curve where the two are furthest apart.
    private func drawEarNames(_ size: CGSize, _ zero: CGFloat, _ left: [CGPoint], _ right: [CGPoint], _ both: (Color, (GraphicsContext, Color) -> Void) -> Void) {
        let inside = left.indices.filter { left[$0].x > Look.inset * 2 && left[$0].x < size.width - Look.inset * 3 }
        guard let i = inside.max(by: { abs(left[$0].y - right[$0].y) < abs(left[$1].y - right[$1].y) }), abs(left[i].y - right[i].y) > 2 else { return }
        for (name, mine, other, color) in [("L", left[i], right[i], Color.signal), ("R", right[i], left[i], .ink)] {
            // Outside the pair, or inside when that would leave the plot.
            let above = mine.y < other.y ? mine.y > 28 : mine.y > size.height - 28
            both(color) { ctx, color in
                ctx.draw(Text(name).font(.otho(.small, bold: true)).foregroundColor(color),
                         at: CGPoint(x: mine.x + 14, y: mine.y + (above ? -6 : 6)), anchor: above ? .bottomLeading : .topLeading)
            }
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
    private static let channels: [(Channel, String)] = [(.both, "Both"), (.left, "Left"), (.right, "Right")]

    var body: some View {
        VStack(alignment: .leading, spacing: Look.apart) {
            numbers
            HStack(spacing: 0) {
                ForEach(Self.shapes, id: \.0) { kind, name in
                    let isChosen = kind == band.kind
                    Button { binding(\.kind).wrappedValue = kind } label: {
                        ResponseMark(bands: [Band(kind: kind, frequency: 630, gain: 10, q: kind == .peak || kind == .notch ? 0.8 : 0.7)], range: 12,
                                     color: isChosen ? .signal : .ink, line: isChosen ? 3 : 1.5, middle: kind.hasGain ? 0.8 : 0.25)
                            .frame(width: 32, height: 24).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(Press()).help(name).accessibilityLabel(name).accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
            HStack(spacing: Look.apart) {
                ForEach(Self.channels, id: \.0) { channel, name in
                    let isChosen = channel == band.channel
                    Button(name) { binding(\.channel).wrappedValue = channel }.buttonStyle(Word(chosen: isChosen)).accessibilityAddTraits(isChosen ? .isSelected : [])
                }
                Spacer(minLength: 0)
                Button("Remove") {
                    var p = tone
                    p.bands.removeAll { $0.id == band.id }
                    selected = nil
                    onChange(p)
                }
                .buttonStyle(Word(quiet: true)).accessibilityLabel("Remove band")
            }
        }
    }

    private var numbers: some View {
        HStack(alignment: .firstTextBaseline, spacing: Look.near) {
            field("Hz", limited(\.frequency, 20...20000), format: .number.precision(.fractionLength(0)))
            if band.kind.hasGain { field("dB", limited(\.gain, -Preset.gainLimit...Preset.gainLimit), format: .number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false))) }
            field("Q", limited(\.q, 0.1...20), format: .number.precision(.fractionLength(2)))
        }
    }

    private func field(_ unit: String, _ value: Binding<Double>, format: FloatingPointFormatStyle<Double>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField(unit, value: value, format: TypedNumber(style: format, grouped: unit == "Hz")).textFieldStyle(.plain).font(.otho(.lead))
            Text(unit).font(.otho(.small)).foregroundStyle(Color.soft).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

/// What some bands do to the sound, as a small line drawn by the engine that plays it.
struct ResponseMark: View {
    let bands: [Band]
    let range: Double
    let color: Color
    let line: CGFloat
    /// Where the untouched level runs, from the top.
    var middle = 0.5
    /// Steps to average on each side. Ten bands are too many bumps for a mark this small.
    var blur = 0
    /// Filled down to the foot, as a solid block with the curve for its top.
    var isForm = false

    var body: some View {
        Canvas { ctx, size in
            let steps = 60, half = (size.height - line) / 2
            let filters = Curve.heard(bands, in: .left).map { Biquad($0, sampleRate: Curve.referenceRate) }
            let levels = (0...steps).map { i in
                filters.reduce(0) { $0 + $1.response(at: 20 * pow(1000, Double(i) / Double(steps)), sampleRate: Curve.referenceRate) }
            }
            let points = (0...steps).map { i in
                let near = levels[max(i - blur, 0)...min(i + blur, steps)]
                let t = Double(i) / Double(steps), db = near.reduce(0, +) / Double(near.count)
                return CGPoint(x: line / 2 + (size.width - line) * t, y: min(max(size.height * middle - half * db / range, line / 2), size.height - line / 2))
            }
            guard isForm else {
                ctx.stroke(Path { $0.addLines(points) }, with: .color(color), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                return
            }
            ctx.fill(Path { path in
                path.move(to: CGPoint(x: 0, y: size.height))
                path.addLine(to: CGPoint(x: 0, y: points[0].y))
                points.forEach { path.addLine(to: $0) }
                path.addLine(to: CGPoint(x: size.width, y: points[steps].y))
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
            }, with: .color(color))
        }
    }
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
    @EnvironmentObject var store: Store
    let tone: Preset
    var foundation: [Band] = []
    var live: DSP?
    var isDimmed = false
    var height: CGFloat = 232
    @Binding var selected: UUID?
    /// True while the sounds are laid out under the curve. A selected band takes their place.
    @Binding var picking: Bool
    var onImport: (() -> Void)?
    /// Set for the master curve, which adds its head and words. True while the preset is being named; the name turns
    /// into a field where it stands.
    var naming: Binding<Bool>?
    let onChange: (Preset) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Look.apart * 0.75) {
                if let naming {
                    EqualizerButton()
                    if naming.wrappedValue { PresetName(tone: tone, isOpen: naming) } else { title(naming) }
                } else {
                    menu
                    Spacer(minLength: 0)
                    AddBandButton(tone: tone, selected: $selected, onChange: onChange)
                }
            }
            .padding(.horizontal, Look.inset)
            CurveEditor(tone: tone, foundation: foundation, live: live, isDimmed: isDimmed, selected: $selected, onChange: onChange)
                .frame(height: height).padding(.top, Look.near)
            if let band = tone.bands.first(where: { $0.id == selected }) {
                BandControls(tone: tone, band: band, selected: $selected, onChange: onChange).padding(.horizontal, Look.inset).padding(.top, Look.apart)
            } else if picking {
                SoundPicker(tone: tone, onImport: onImport) { next in
                    // The curve swings over to the new sound.
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.3)) { onChange(next) }
                }
                .padding(.horizontal, Look.inset).padding(.top, Look.apart)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: selected)
        .animation(.easeOut(duration: 0.2), value: picking)
    }

    private func title(_ naming: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: Look.tight) {
            menu
            HStack(spacing: Look.apart) {
                CompareButton()
                Button("Save") { naming.wrappedValue = true }.buttonStyle(Word()).accessibilityLabel("Save as preset")
                Spacer(minLength: 0)
                AddBandButton(tone: tone, selected: $selected, onChange: onChange)
            }
        }
    }

    /// The sound's name, which opens the others.
    private var menu: some View {
        let isMain = naming != nil, isOpen = picking && selected == nil, name = store.displayName(tone)
        return Button {
            picking = !isOpen
            selected = nil
        } label: {
            HStack(spacing: Look.tight) {
                // Only the panel's own sound may take a second line.
                Text(name).font(.otho(isMain ? .display : .lead, bold: true)).lineLimit(isMain ? 2 : 1).minimumScaleFactor(isMain ? 0.7 : 1).multilineTextAlignment(.leading)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.soft)
                    .rotationEffect(.degrees(isOpen ? 180 : 0)).accessibilityHidden(true)
            }
        }
        .buttonStyle(Press()).accessibilityLabel("Sound: \(name)").accessibilityHint(isOpen ? "Closes the sounds" : "Shows the sounds")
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
            // The name's own line holds the height, so the panel stays put while it is typed.
            Text(" ").font(.otho(.display, bold: true)).frame(maxWidth: .infinity)
                .overlay {
                    TextField("Preset name", text: $name).textFieldStyle(.plain).font(.otho(.display, bold: true)).onSubmit(commit)
                        .focused($isFocused).task { name = tone.name; isFocused = true }
                }
                .overlay(alignment: .bottom) { Color.ink.frame(height: 1) }
            HStack(spacing: Look.apart) {
                Button("Save", action: commit).buttonStyle(Word(chosen: true)).disabled(isBlank)
                Button("Cancel") { isOpen = false }.buttonStyle(Word(quiet: true))
            }
            .frame(height: 28)
        }
    }

    private func commit() {
        guard !isBlank else { return }
        store.savePreset(as: name)
        isOpen = false
    }
}

/// Every sound as the form it makes. It stays open while sounds are tried, and the curve above follows each one.
struct SoundPicker: View {
    @EnvironmentObject var store: Store
    let tone: Preset
    var onImport: (() -> Void)?
    let onPick: (Preset) -> Void

    private var saved: [Preset] { store.settings.presets }

    var body: some View {
        VStack(alignment: .leading, spacing: Look.apart) {
            // A saved sound takes the place of a built-in one with its name.
            grid(Preset.builtIn.filter { sound in !saved.contains { $0.name == sound.name } })
            if !saved.isEmpty { grid(saved) }
            HStack(spacing: Look.apart) {
                if let onImport { Button("Import file…", action: onImport) }
                Button("Export…") { store.exportPreset(tone) }
                Spacer(minLength: 0)
                if saved.contains(where: { $0.name == tone.name }) {
                    Button("Delete") { store.deletePreset(tone.name) }.accessibilityLabel("Delete \(tone.name)")
                }
            }
            .buttonStyle(Word(quiet: true))
        }
    }

    private func grid(_ sounds: [Preset]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Look.near, alignment: .topLeading), count: 3), alignment: .leading, spacing: Look.apart) {
            ForEach(sounds, id: \.name) { sound in
                SoundTile(sound: sound, isChosen: sound.name == tone.name) { onPick(sound) }
            }
        }
    }
}

private struct SoundTile: View {
    let sound: Preset
    let isChosen: Bool
    let pick: () -> Void
    @State private var isOver = false

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: Look.tight) {
                ResponseMark(bands: sound.bands, range: 10, color: isChosen ? .signal : isOver ? .ink : .off, line: 0, blur: 6, isForm: true)
                    .frame(height: 48)
                Text(sound.name).font(.otho(.body, bold: isChosen)).foregroundStyle(isChosen ? Color.signal : .ink)
                    .lineLimit(2).lineSpacing(3).multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isOver = $0 }
        .animation(.easeOut(duration: 0.12), value: isOver)
        .accessibilityLabel(sound.name).accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
