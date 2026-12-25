import SwiftUI

/// How things move, in both apps. Four speeds, each for one kind of change. With Reduce Motion on, nothing travels:
/// what changes place does so at once, and what appears only fades in.
@MainActor
enum Motion {
    static var isReduced: Bool {
        #if DEBUG
        if CommandLine.arguments.contains("--still") { return true }
        #endif
        #if os(macOS)
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #else
        return UIAccessibility.isReduceMotionEnabled
        #endif
    }

    /// Answers the pointer or the finger: hover, press, a colour.
    static let quick = Animation.easeOut(duration: 0.12)
    /// Small solid things that are held or flipped: a dot, a switch.
    static var touch: Animation? { isReduced ? nil : .spring(duration: 0.25, bounce: 0.3) }
    /// The sound itself: the curve, its dots, the head.
    static var swing: Animation? { isReduced ? nil : .spring(duration: 0.45, bounce: 0.25) }
    /// Red filling a place of its own.
    static var flood: Animation? { isReduced ? nil : .timingCurve(0.3, 0, 0.2, 1, duration: 0.9) }
    /// Room made or given back for something that opens. The Mac's window moves with it.
    static var reveal: Animation? { isReduced ? nil : .timingCurve(0.35, 0.1, 0.15, 1, duration: 0.32) }

    /// The edge of that room as it grows, ahead of what it makes room for.
    static var lead: Animation? { isReduced ? nil : .timingCurve(0.1, 0.5, 0.2, 1, duration: 0.3) }

    /// What opens settles into the room once it is there, and leaves before the room closes.
    static var opening: AnyTransition {
        let fade = AnyTransition.opacity
        return .asymmetric(insertion: isReduced ? fade.animation(.easeOut(duration: 0.15)) : fade.combined(with: .offset(y: -8)).animation(.easeOut(duration: 0.2).delay(0.14)),
                           // Its room is gone at once when nothing travels, so it may not stay behind on what took the room.
                           removal: isReduced ? .identity : fade.animation(.easeIn(duration: 0.08)))
    }
}

extension View {
    /// A name that gives way to another: the old one is gone before the next one settles.
    func turns(with name: some Hashable) -> some View { id(name).transition(Motion.opening) }

    /// Numbers that turn into others.
    func rolls(with value: some Equatable) -> some View {
        contentTransition(Motion.isReduced ? .opacity : .numericText()).animation(Motion.swing ?? .easeOut(duration: 0.15), value: value)
    }

    /// Stands up from its foot, each a moment after the one before it.
    func grows(_ isUp: Bool, order: Int) -> some View {
        scaleEffect(y: isUp || Motion.isReduced ? 1 : 0, anchor: .bottom)
            .animation(isUp ? Motion.swing?.delay(Double(min(order, 8)) * 0.025) : Motion.quick, value: isUp)
    }

    /// The head's nod to another sound, or to an answer.
    func nods<Sound: Equatable>(at sound: Sound) -> some View {
        keyframeAnimator(initialValue: 0.0, trigger: Motion.isReduced ? nil : sound) { face, tilt in
            face.rotationEffect(.degrees(tilt), anchor: .bottom)
        } keyframes: { _ in
            SpringKeyframe(9, duration: 0.14)
            SpringKeyframe(0, duration: 0.4, spring: .bouncy)
        }
    }
}
