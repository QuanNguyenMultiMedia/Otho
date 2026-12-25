import SwiftUI
import TonalCore

// The colours and the drawn sound, shared by the Mac and iPhone apps.
// Red always means "in the sound": the curve, the head, the choice that is heard.

extension Color {
    static let signal = pair(light: 0xE8272B, dark: 0xF53B3D)
    /// The red where the music is.
    static let lit = pair(light: 0xFF7A4D, dark: 0xFF8A5C)
    static let ground = pair(light: 0xFFFFFF, dark: 0x0E0E0E)
    static let ink = pair(light: 0x111111, dark: 0xFFFFFF)
    static let soft = pair(light: 0x737373, dark: 0x8C8C8C)
    /// Shapes that are out of the sound.
    static let off = pair(light: 0xCCCCCC, dark: 0x4D4D4D)
    /// Tracks: there to be found, not seen.
    static let faint = pair(light: 0xE3E3E3, dark: 0x2E2E2E)
    static let alarm = pair(light: 0xB3200F, dark: 0xFF7A66)

    private static func pair(light: UInt32, dark: UInt32) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { NSColor(cgColor: cg($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light))! })
        #else
        Color(uiColor: UIColor { UIColor(cgColor: cg($0.userInterfaceStyle == .dark ? dark : light)) })
        #endif
    }

    private static func cg(_ hex: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

/// Where the frequencies stand across a curve. What can be heard keeps to the margins; the form runs on to the edges.
struct Axis {
    let width: CGFloat, leading: CGFloat, trailing: CGFloat
    private static let low = 20.0, high = 20000.0
    private var run: CGFloat { max(width - leading - trailing, 1) }

    func x(_ frequency: Double) -> CGFloat { leading + run * log(frequency / Self.low) / log(Self.high / Self.low) }
    func frequency(_ x: CGFloat) -> Double { min(max(unbound(x), Self.low), Self.high) }
    /// Past what can be heard as well, so the form leaves the screen in its own shape.
    fileprivate func unbound(_ x: CGFloat) -> Double {
        min(Self.low * pow(Self.high / Self.low, Double((x - leading) / run)), Curve.referenceRate * 0.49)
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
struct CurvePlot: View, Animatable {
    /// Points across each curve.
    static let count = 201

    /// Tone left and right, foundation left and right, then the scale and how far the sound is in.
    var curves: Samples
    let axis: Axis
    let labels: Font
    /// The music, while there is some to show.
    var live: DSP?
    /// The point that was just taken.
    var ring: Ring?
    /// Where the head is, as the red comes from there.
    var head = UnitPoint.topLeading
    @State private var analyzer = SpectrumAnalyzer()
    @State private var isSounding = false
    @State private var isRinging = false

    struct Ring: Equatable {
        static let length = 1.2
        let place: CGPoint
        var start = Date.now
    }

    init(tone: [Band], foundation: [Band] = [], axis: Axis, range: Double, isHeard: Bool, labels: Font, live: DSP? = nil, ring: Ring? = nil, head: UnitPoint = .topLeading) {
        let places = (0..<Self.count).map { axis.unbound(axis.width * CGFloat($0) / CGFloat(Self.count - 1)) }
        func levels(_ bands: [Band], _ ear: Channel) -> [Double] {
            let filters = Curve.heard(bands, in: ear).map { Biquad($0, sampleRate: Curve.referenceRate) }
            return places.map { place in filters.reduce(0) { $0 + $1.response(at: place, sampleRate: Curve.referenceRate) } }
        }
        curves = Samples(values: levels(tone, .left) + levels(tone, .right) + levels(foundation, .left) + levels(foundation, .right) + [range, isHeard ? 1 : 0])
        self.axis = axis
        self.labels = labels
        self.live = live
        self.ring = ring
        self.head = head
    }

    /// Decibels from the middle to the top that show these bands whole.
    static func range(tone: [Band], foundation: [Band] = []) -> Double {
        func notchless(_ bands: [Band]) -> [Band] { bands.filter { $0.kind != .notch } }
        let peak = (tone + foundation).map { band in
            [Channel.left, .right].map { ear in
                max(abs(Curve.response(Curve.heard(notchless(tone), in: ear), at: band.frequency)),
                    abs(Curve.response(Curve.heard(notchless(foundation), in: ear), at: band.frequency)))
            }.max() ?? 0
        }.max() ?? 0
        // A boost or a dip can still be growing where the form leaves the screen, and a sharp shelf peaks beside its own frequency.
        let top = Curve.referenceRate * 0.49, places = (0...48).map { 10 * pow(top / 10, Double($0) / 48) }
        let anywhere = places.flatMap { place in
            [Channel.left, .right].flatMap { ear in [tone, foundation].map { abs(Curve.response(Curve.heard($0.filter { $0.kind.hasGain }, in: ear), at: place)) } }
        }.max() ?? 0
        // Below a steep cut the curve has no floor; it runs off the bottom instead of flattening the rest.
        return min(max(9, peak + 3, anywhere + 1), Preset.gainLimit + 3)
    }

    nonisolated var animatableData: Samples {
        get { curves }
        set { curves = newValue }
    }

    var body: some View {
        // Redrawn only while something moves; in silence it just looks for sound a few times a second.
        TimelineView(.animation(minimumInterval: isRinging ? 1 / 60 : isSounding ? 1 / 30 : 1 / 4, paused: live == nil && !isRinging)) { time in
            let music = music(at: time.date)
            drawing(music, at: time.date).onChange(of: music.contains { $0 > 0.01 }, initial: true) { isSounding = $1 }
        }
        .task(id: ring) {
            guard let ring else { return }
            isRinging = true
            try? await Task.sleep(for: .seconds(Ring.length + ring.start.timeIntervalSinceNow))
            if !Task.isCancelled { isRinging = false }
        }
        .task { try? await Self.shader(size: CGSize(width: 1, height: 1)).compile(as: .shapeStyle) }
    }

    static let silence = [Float](repeating: 0, count: SpectrumAnalyzer.points)

    private func music(at time: Date) -> [Float] {
        guard let live else { return Self.silence }
        let levels = analyzer.update(from: live.spectrum, sampleRate: live.sampleRate, at: time.timeIntervalSinceReferenceDate), last = levels.count - 1
        return levels.indices.map { Float((levels[max($0 - 1, 0)] + 2 * levels[$0] + levels[min($0 + 1, last)]) / 4) }
    }

    /// False where the shader wasn't built; the red is then flat.
    static let hasShader = Bundle.main.url(forResource: "default", withExtension: "metallib") != nil

    /// The red of Face/Form.metal.
    static func ink(size: CGSize, axis: Axis? = nil, heard: Double, head: UnitPoint, ring: Ring? = nil, at time: Date = .now, music: [Float] = silence, off: Color = .off) -> GraphicsContext.Shading {
        hasShader ? .shader(shader(size: size, axis: axis, heard: heard, head: head, ring: ring, at: time, music: music, off: off))
            : .color(off.mix(with: .signal, by: min(max(heard, 0), 1)))
    }

    private static func shader(size: CGSize, axis: Axis? = nil, heard: Double = 1, head: UnitPoint = .topLeading, ring: Ring? = nil, at time: Date = .now, music: [Float] = silence, off: Color = .off) -> Shader {
        let age = ring.map { time.timeIntervalSince($0.start) } ?? Ring.length
        return ShaderLibrary.default.soundForm(.float2(size), .float2(axis?.leading ?? 0, axis?.trailing ?? 0), .color(off), .color(.signal), .color(.lit), .float(heard),
                                               .float2(head.x, head.y), .float4(ring?.place.x ?? 0, ring?.place.y ?? 0, max(age, 0), age >= 0 && age < Ring.length ? 1 : 0), .floatArray(music))
    }

    /// The live output, a second form standing on the same line, behind the curve.
    private func drawMusic(_ ctx: GraphicsContext, _ size: CGSize, _ levels: [Float]) {
        guard levels.contains(where: { $0 > 0.01 }) else { return }
        let last = levels.count - 1, zero = size.height / 2
        let points = levels.indices.map { i in
            CGPoint(x: axis.leading + (size.width - axis.leading - axis.trailing) * CGFloat(i) / CGFloat(last), y: zero * (1 - CGFloat(levels[i])))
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

    private func drawing(_ music: [Float], at time: Date) -> some View {
        Canvas { ctx, size in
            drawMusic(ctx, size, music)
            let n = Self.count, range = curves.values[4 * n], heard = min(max(curves.values[4 * n + 1], 0), 1), zero = size.height / 2
            let y = { (db: Double) in zero - CGFloat(min(max(db / range, -1), 1)) * zero }
            func points(_ curve: Int) -> [CGPoint] {
                (0..<n).map { CGPoint(x: size.width * CGFloat($0) / CGFloat(n - 1), y: y(curves.values[curve * n + $0])) }
            }
            /// Read from what is drawn, so a line that goes away sinks into the other first.
            func differ(_ a: Int, _ b: Int) -> Bool { (0..<n).contains { abs(curves.values[a * n + $0] - curves.values[b * n + $0]) > 0.02 } }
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
            ctx.fill(form, with: Self.ink(size: size, axis: axis, heard: heard, head: head, ring: ring, at: time, music: music))
            /// Once for the field and once, in the ground's colour while it is red, for the part on the form.
            func both(_ color: Color, _ draw: (GraphicsContext, Color) -> Void) { draw(ctx, color); draw(on, .ink.mix(with: .ground, by: heard)) }

            for db in [6.0, -6] {
                both(.soft) { ctx, color in
                    ctx.draw(Text(db > 0 ? "+6" : "−6").font(labels).foregroundColor(color), at: CGPoint(x: size.width - axis.trailing / 2, y: y(db)))
                }
            }
            if curves.values[2 * n..<4 * n].contains(where: { abs($0) > 0.02 }) {
                for curve in differ(2, 3) ? [2, 3] : [2] {
                    let line = Path { $0.addLines(points(curve)) }
                    both(.soft) { ctx, color in ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1, lineJoin: .round)) }
                }
            }
            ctx.stroke(base, with: .color(.ink), lineWidth: 1)
            // The right ear as a line over the left ear's form.
            guard differ(0, 1) else { return }
            let right = points(1)
            ctx.stroke(Path { $0.addLines(right) }, with: .color(.ink), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            drawEarNames(size, zero, left, right, both)
        }
    }

    /// Names each ear's curve where the two are furthest apart.
    private func drawEarNames(_ size: CGSize, _ zero: CGFloat, _ left: [CGPoint], _ right: [CGPoint], _ both: (Color, (GraphicsContext, Color) -> Void) -> Void) {
        let inside = left.indices.filter { left[$0].x > axis.leading * 2 && left[$0].x < size.width - axis.trailing * 3 }
        guard let i = inside.max(by: { abs(left[$0].y - right[$0].y) < abs(left[$1].y - right[$1].y) }), abs(left[i].y - right[i].y) > 2 else { return }
        for (name, mine, other, color) in [("L", left[i], right[i], Color.signal), ("R", right[i], left[i], .ink)] {
            // Outside the pair, or inside when that would leave the plot.
            let above = mine.y < other.y ? mine.y > 28 : mine.y > size.height - 28
            both(color) { ctx, color in
                // The further one is a band's own peak, so its name stands clear of the dot.
                let isPeak = abs(mine.y - zero) > abs(other.y - zero)
                ctx.draw(Text(name).font(labels.bold()).foregroundColor(color), at: CGPoint(x: mine.x + (isPeak ? 18 : 0), y: mine.y + (above ? -6 : 6)),
                         anchor: isPeak ? (above ? .bottomLeading : .topLeading) : above ? .bottom : .top)
            }
        }
    }
}

/// What some bands do to the sound, as a small line drawn by the engine that plays it.
struct ResponseMark: View {
    let color: Color
    let line: CGFloat
    /// Filled down to the foot, as a solid block with the curve for its top.
    let isForm: Bool
    private let trace: Trace

    /// - Parameters:
    ///   - middle: Where the untouched level runs, from the top.
    ///   - blur: Steps to average on each side. Ten bands are too many bumps for a mark this small.
    init(bands: [Band], range: Double, color: Color, line: CGFloat, middle: Double = 0.5, blur: Int = 0, isForm: Bool = false) {
        self.color = color
        self.line = line
        self.isForm = isForm
        let steps = Trace.steps, filters = Curve.heard(bands, in: .left).map { Biquad($0, sampleRate: Curve.referenceRate) }
        // Past both ends as well, so the average stays even there.
        let levels = (-blur...steps + blur).map { i in
            filters.reduce(0) { $0 + $1.response(at: min(20 * pow(1000, Double(i) / Double(steps)), Curve.referenceRate * 0.49), sampleRate: Curve.referenceRate) }
        }
        trace = Trace(marks: Samples(values: (0...steps).map { i in
            // The nearer a step, the more it counts.
            let sum = (-blur...blur).reduce(0) { $0 + levels[i + blur + $1] * Double(blur + 1 - abs($1)) }
            return sum / Double((blur + 1) * (blur + 1)) / range
        } + [middle, line]), isForm: isForm)
    }

    var body: some View {
        if isForm { trace.fill(color) } else { trace.stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)) }
    }

    /// The curve as a shape that turns into another one.
    private struct Trace: Shape {
        static let steps = 60
        /// The level at each step as a part of the range, then where the untouched level runs and the line's width.
        var marks: Samples
        let isForm: Bool

        var animatableData: Samples {
            get { marks }
            set { marks = newValue }
        }

        func path(in rect: CGRect) -> Path {
            let steps = Self.steps, middle = marks.values[steps + 1], line = marks.values[steps + 2], half = (rect.height - line) / 2
            let points = (0...steps).map { i in
                CGPoint(x: line / 2 + (rect.width - line) * Double(i) / Double(steps),
                        y: min(max(rect.height * middle - half * marks.values[i], line / 2), rect.height - line / 2))
            }
            return Path { path in
                guard isForm else { path.addLines(points); return }
                path.move(to: CGPoint(x: 0, y: rect.height))
                points.forEach { path.addLine(to: $0) }
                path.addLine(to: CGPoint(x: rect.width, y: rect.height))
                path.closeSubpath()
            }
        }
    }
}
