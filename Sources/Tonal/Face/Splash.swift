import SwiftUI

// The opening, shared by the Mac and iPhone apps: red all over with the head in it, which then goes to its own place on the
// screen while the red drains into it. It covers what is there because it turns into it, and it lets every touch through.

extension EnvironmentValues {
    /// The opening is still running.
    @Entry var isOpening = false
}

extension View {
    /// Opens with the splash, unless nothing may travel.
    func splash(isOn: Bool, plays: Bool = true) -> some View { modifier(Splash(isOn: isOn, isOver: !plays || Motion.isReduced)) }

    /// The head the splash ends on. The splash draws it until then.
    func isHead() -> some View { modifier(HeadStand()) }

    /// Comes up a moment after the one before it, the first time its screen shows.
    func comes(_ order: Int) -> some View { modifier(Coming(order: order)) }
}

private struct HeadPlace: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

private struct HeadStand: ViewModifier {
    @Environment(\.isOpening) private var isOpening

    func body(content: Content) -> some View {
        content.opacity(isOpening ? 0 : 1).anchorPreference(key: HeadPlace.self, value: .bounds) { $0 }
    }
}

private struct Coming: ViewModifier {
    let order: Int
    @Environment(\.isOpening) private var isOpening
    @State private var isIn = false

    func body(content: Content) -> some View {
        content.opacity(isIn ? 1 : 0).offset(y: isIn || Motion.isReduced ? 0 : 12)
            .onAppear {
                let start = isOpening ? Splash.uncovered : 0
                withAnimation(Motion.isReduced ? .easeOut(duration: 0.15) : .easeOut(duration: 0.35).delay(start + Double(order) * 0.09)) { isIn = true }
            }
    }
}

struct Splash: ViewModifier {
    /// When the head leaves for its place.
    static let leaving = 0.7
    /// When the red has left most of the screen, so what is under it can start to move.
    static let uncovered = leaving + 0.25

    /// The equalizer is in the sound, so the head wears its earbud.
    let isOn: Bool
    @State var isOver: Bool

    func body(content: Content) -> some View {
        content.environment(\.isOpening, !isOver).overlayPreferenceValue(HeadPlace.self) { place in
            if !isOver {
                GeometryReader { space in
                    Cover(isOn: isOn, home: place.map { space[$0] }, size: space.size) { isOver = true }
                }
                .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    private struct Cover: View {
        let isOn: Bool, home: CGRect?, size: CGSize
        let done: () -> Void
        @State private var isUp = false
        @State private var isWorn = false
        @State private var isHome = false
        @State private var isTinted = false
        @State private var heard = 1.0
        @State private var start = Date.now.addingTimeInterval(0.2)

        var body: some View {
            let side = min(size.width, size.height) * 0.5
            let middle = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
            let end = home ?? middle, place = isHome ? end : middle
            ZStack {
                Flood(heard: heard, head: UnitPoint(x: end.midX / max(size.width, 1), y: end.midY / max(size.height, 1)),
                      ring: .init(place: CGPoint(x: middle.midX, y: middle.midY), start: start), off: .clear)
                Head(isWorn: isWorn, isOn: isOn, tint: isTinted ? 1 : 0)
                    .scaleEffect(isUp ? 1 : 0.8)
                    .frame(width: place.width, height: place.height).position(x: place.midX, y: place.midY)
            }
            .onAppear {
                withAnimation(Motion.swing) { isUp = true }
                withAnimation(Motion.swing?.delay(0.2)) { isWorn = isOn }
                withAnimation(Motion.swing?.delay(Self.leaving)) { isHome = true }
                withAnimation(.easeInOut(duration: 0.25).delay(Self.leaving + 0.25)) { isTinted = true }
                withAnimation(Motion.flood?.delay(Self.leaving), completionCriteria: .removed) { heard = 0 } completion: { done() }
            }
        }

        private static var leaving: Double { Splash.leaving }
    }

    /// White on the red, then in the colours it has on the screen.
    private struct Head: View, Animatable {
        let isWorn: Bool, isOn: Bool
        var tint: Double
        nonisolated var animatableData: Double { get { tint } set { tint = newValue } }

        var body: some View {
            Face(wearing: isWorn, isHeard: true, ground: .signal.mix(with: .ground, by: tint), ink: .white.mix(with: isOn ? .signal : .off, by: tint))
        }
    }
}

/// Red that runs out from the head, or back into it, with one ring through it.
struct Flood: View, Animatable {
    var heard: Double
    let head: UnitPoint
    let ring: CurvePlot.Ring
    let off: Color
    @State private var isRinging = true

    nonisolated var animatableData: Double { get { heard } set { heard = newValue } }

    var body: some View {
        TimelineView(.animation(paused: !isRinging || Motion.isReduced)) { time in
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: CurvePlot.ink(size: size, heard: heard, head: head, ring: Motion.isReduced ? nil : ring, at: time.date, off: off))
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(CurvePlot.Ring.length + ring.start.timeIntervalSinceNow))
            if !Task.isCancelled { isRinging = false }
        }
    }
}
