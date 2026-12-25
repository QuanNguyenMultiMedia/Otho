import SwiftUI

/// The smiling head from the logo; `FaceShape` holds its curves. It wears its earbud while the equalizer is in the sound.
struct Face: View, Animatable {
    /// Its height at the top of a panel.
    static let size: CGFloat = 80

    let ground: Color
    let ink: Color
    /// 0 with the earbud out, 1 with it in. In between it slides through the edge of the head.
    private var worn: Double
    /// 0 out of the sound, 1 in it.
    private var lit: Double

    init(wearing: Bool, isHeard: Bool, ground: Color, ink: Color = .signal) {
        self.ground = ground
        self.ink = ink
        worn = wearing ? 1 : 0
        lit = isHeard ? 1 : 0
    }

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { .init(worn, lit) }
        set { (worn, lit) = (newValue.first, newValue.second) }
    }

    var body: some View {
        Canvas { ctx, size in
            // The mark's own space: head radius 200, nose to the right.
            let scale = min(size.width / 432, size.height / 412)
            ctx.translateBy(x: size.width / 2 - 11 * scale, y: size.height / 2)
            ctx.scaleBy(x: scale, y: scale)
            ctx.fill(Self.head, with: .color(Color.off.mix(with: ink, by: min(max(lit, 0), 1))))
            // The lines run past the edge; on another colour that would show.
            ctx.clip(to: Self.head)
            if worn > 0 {
                ctx.fill(Self.bud.applying(.init(translationX: (worn - 1) * 230, y: (worn - 1) * 110)), with: .color(ground))
            }
            for line in [FaceShape.eye, FaceShape.smile] {
                ctx.stroke(Self.curve(line), with: .color(ground), style: .init(lineWidth: FaceShape.line, lineCap: .round))
            }
        }
        .aspectRatio(432 / 412, contentMode: .fit)
    }

    static let head: Path = {
        var p = curve(FaceShape.head[0])
        for c in FaceShape.head.dropFirst() { p.addCurve(to: point(c, 6), control1: point(c, 2), control2: point(c, 4)) }
        p.closeSubpath()
        return p
    }()

    private static func point(_ c: [Double], _ i: Int) -> CGPoint { .init(x: c[i], y: c[i + 1]) }

    static func curve(_ c: [Double]) -> Path {
        Path { $0.move(to: point(c, 0)); $0.addCurve(to: point(c, 6), control1: point(c, 2), control2: point(c, 4)) }
    }

    static let bud: Path = {
        let bulb = 33.0, stem = 36.0, end = 122.0, fillet = 12.0, inner = stem - bulb
        let y = sqrt(pow(bulb + fillet, 2) - pow(inner + fillet, 2))
        var p = Path()
        p.addArc(center: .zero, radius: bulb, startAngle: .degrees(180), endAngle: .radians(atan2(y, inner + fillet)), clockwise: false)
        p.addArc(center: .init(x: inner + fillet, y: y), radius: fillet, startAngle: .radians(atan2(-y, -inner - fillet)), endAngle: .degrees(180), clockwise: true)
        p.addArc(center: .init(x: inner - stem / 2, y: end), radius: stem / 2, startAngle: .zero, endAngle: .degrees(180), clockwise: false)
        p.closeSubpath()
        return p.applying(.init(translationX: -34, y: -16).rotated(by: -18 * .pi / 180))
    }()
}
