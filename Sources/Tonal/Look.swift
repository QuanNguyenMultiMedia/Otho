import AppKit
import SwiftUI

// One red shape on an empty field, dots for what can be held, words for what can be pressed.
// Red always means "in the sound": the curve, the head, the choice that is heard.

extension Color {
    static let signal = pair(light: 0xE8272B, dark: 0xF53B3D)
    static let ground = pair(light: 0xFFFFFF, dark: 0x0E0E0E)
    static let ink = pair(light: 0x111111, dark: 0xFFFFFF)
    static let soft = pair(light: 0x737373, dark: 0x8C8C8C)
    /// Shapes that are out of the sound.
    static let off = pair(light: 0xCCCCCC, dark: 0x4D4D4D)
    /// Tracks: there to be found, not seen.
    static let faint = pair(light: 0xE3E3E3, dark: 0x2E2E2E)
    static let alarm = pair(light: 0xB3200F, dark: 0xFF7A66)

    private static func pair(light: UInt32, dark: UInt32) -> Color {
        func color(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(dark) : color(light) })
    }
}

extension Font {
    /// The only sizes there are, each far enough from the next to be told apart at a glance.
    enum Step: CGFloat {
        /// What a thing is called, or measured in.
        case small = 11
        /// What can be read or pressed.
        case body = 13
        /// What is being worked on in an open section.
        case lead = 20
        /// The two things the panel is about: the sound's name and the volume.
        case display = 36
        /// The two sides of the listening test.
        case letter = 144
    }

    static func otho(_ step: Step, bold: Bool = false) -> Font { .custom(bold ? "HiraginoSans-W6" : "HiraginoSans-W3", fixedSize: step.rawValue) }
}

/// The panel's one rhythm, each step about twice the last: `tight` inside a thing, `near` between things of a kind,
/// `apart` between a thing and what belongs to it, `far` between groups.
enum Look {
    static let width: CGFloat = 440
    static let radius: CGFloat = 16
    static let inset: CGFloat = 32
    static let tight: CGFloat = 8
    static let near: CGFloat = 16
    static let apart: CGFloat = 32
    static let far: CGFloat = 56
}

/// A word that acts when clicked. Red while it is the choice, soft when it only leads away.
struct Word: ButtonStyle {
    var chosen = false
    var quiet = false

    func makeBody(configuration: Configuration) -> some View {
        Press().makeBody(configuration: configuration)
            .font(.otho(.body, bold: chosen)).lineLimit(1).foregroundStyle(chosen ? Color.signal : quiet ? .soft : .ink)
    }
}

/// Anything else that acts when clicked, in its own type.
struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Surface(configuration: configuration) }

    private struct Surface: View {
        let configuration: Configuration
        @State private var isOver = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .contentShape(Rectangle().inset(by: -4))
                .opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.4 : isOver ? 0.65 : 1)
                .onHover { isOver = $0 }
        }
    }
}

/// A line with a dot at one end or the other, like a fader with two places. Ink when on, so red stays with the sound.
struct DotSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.isOn
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 0) {
                configuration.label.font(.otho(.body)).foregroundStyle(Color.ink).lineLimit(1)
                Spacer(minLength: Look.tight)
                Rectangle().fill(isOn ? Color.ink : Color.faint).frame(width: 28, height: 2)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle().fill(isOn ? Color.ink : Color.ground).overlay(Circle().strokeBorder(isOn ? Color.ink : Color.soft, lineWidth: 2)).frame(width: 14, height: 14)
                    }
                    .frame(height: 20)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.25, bounce: 0.3), value: isOn)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// A value with a resting point it clicks into: full volume, or the middle of the balance.
struct Travel {
    let range: ClosedRange<Double>
    let rest: Double

    static let volume = Travel(range: 0...2, rest: 1)
    static let balance = Travel(range: -1...1, rest: 0)

    private var span: Double { range.upperBound - range.lowerBound }
    func fraction(_ value: Double) -> Double { (value - range.lowerBound) / span }
    func value(at fraction: Double) -> Double { range.lowerBound + fraction * span }

    /// Whole percents, held at the rest point; the trackpad ticks on arrival.
    @MainActor func set(_ value: Binding<Double>, to raw: Double) {
        let near = abs(raw - rest) < span * 0.015
        let next = near ? rest : (min(max(raw, range.lowerBound), range.upperBound) * 100).rounded() / 100
        guard next != value.wrappedValue else { return }
        if next == rest || next == range.lowerBound || next == range.upperBound {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        value.wrappedValue = next
    }

    /// One step, past the rest point's hold.
    func step(_ value: Binding<Double>, _ direction: Double) {
        value.wrappedValue = min(max(((value.wrappedValue + direction * 0.05) * 100).rounded() / 100, range.lowerBound), range.upperBound)
    }
}

private extension View {
    func slides(_ name: String, _ value: Binding<Double>, _ travel: Travel) -> some View {
        focusable(interactions: .activate)
            .onKeyPress(keys: [.leftArrow, .downArrow]) { _ in travel.step(value, -1); return .handled }
            .onKeyPress(keys: [.rightArrow, .upArrow]) { _ in travel.step(value, 1); return .handled }
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityValue(Text(value.wrappedValue, format: .percent.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { travel.step(value, $0 == .increment ? 1 : -1) }
    }
}

/// A dot on a line, with a mark at the rest point. The line is inked from the start, or from the middle for a balance.
struct Fader: View {
    let name: String
    @Binding var value: Double
    var travel = Travel.volume
    var dot: CGFloat = 12
    /// Where on the dot it was taken, so it doesn't jump to the pointer.
    @State private var grip: CGFloat?

    var body: some View {
        GeometryReader { geo in
            let run = geo.size.width - dot, mid = geo.size.height / 2
            let x = dot / 2 + run * travel.fraction(value), rest = dot / 2 + run * travel.fraction(travel.rest)
            let from = travel.range.lowerBound < 0 ? rest : 0
            ZStack {
                Rectangle().fill(Color.faint).frame(height: 2).position(x: geo.size.width / 2, y: mid)
                Rectangle().fill(Color.ink).frame(width: abs(x - from), height: 2).position(x: (x + from) / 2, y: mid)
                if abs(x - rest) > dot / 2 + 2 { Rectangle().fill(Color.off).frame(width: 1.5, height: 8).position(x: rest, y: mid) }
                Circle().fill(Color.ink).frame(width: dot, height: dot).position(x: x, y: mid)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let held = grip ?? (abs(drag.startLocation.x - x) <= dot ? x - drag.startLocation.x : 0)
                    grip = held
                    travel.set($value, to: travel.value(at: (drag.location.x + held - dot / 2) / max(run, 1)))
                }
                .onEnded { _ in grip = nil })
        }
        .frame(height: 24)
        .slides(name, $value, travel)
    }
}

/// A menu that shows as its current choice, with a small chevron.
struct ChoiceMenu<Items: View>: View {
    let title: String
    var font = Font.otho(.body)
    var lines = 1
    @ViewBuilder let items: Items

    var body: some View {
        Menu { items } label: {
            HStack(spacing: 6) {
                Text(title).font(font).lineLimit(lines).minimumScaleFactor(lines > 1 ? 0.7 : 1).multilineTextAlignment(.leading)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.soft).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(Press()).menuIndicator(.hidden)
    }
}

extension View {
    /// A text field as a ruled line.
    func ruled(_ rule: Color) -> some View {
        textFieldStyle(.plain).padding(.bottom, 4).overlay(alignment: .bottom) { rule.frame(height: 1) }
    }
}

/// The name as drawn for the logo, its last letter the head. The strokes are those of `word` in art/logo/build.py.
struct Wordmark: View {
    let height: CGFloat

    var body: some View {
        // From the tip of the t to the foot of the letters, and out to the nose.
        let top = -107.0, tall = 324.0, wide = 859.0, scale = height / tall
        Canvas { ctx, _ in
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: 17, y: -top)
            let letters = Path { p in
                p.addEllipse(in: CGRect(x: 0, y: 6, width: 194, height: 194))
                p.move(to: .init(x: 280, y: -58)); p.addLine(to: .init(x: 280, y: 140))
                p.addQuadCurve(to: .init(x: 336, y: 200), control: .init(x: 280, y: 200)); p.addLine(to: .init(x: 344, y: 200))
                p.move(to: .init(x: 234, y: 6)); p.addLine(to: .init(x: 344, y: 6))
                p.move(to: .init(x: 416, y: 200)); p.addLine(to: .init(x: 416, y: -90))
                p.move(to: .init(x: 416, y: 84))
                p.addCurve(to: .init(x: 486, y: 4), control1: .init(x: 416, y: 30), control2: .init(x: 448, y: 4))
                p.addCurve(to: .init(x: 554, y: 84), control1: .init(x: 524, y: 4), control2: .init(x: 554, y: 30))
                p.addLine(to: .init(x: 554, y: 200))
            }
            ctx.stroke(letters, with: .color(.ink), style: StrokeStyle(lineWidth: 34, lineCap: .round, lineJoin: .round))
            ctx.translateBy(x: 711, y: 102)
            ctx.scaleBy(x: 0.55, y: 0.55)
            ctx.fill(Face.head, with: .color(.signal))
            ctx.fill(Face.bud, with: .color(.ground))
            for line in [FaceShape.eye, FaceShape.smile] {
                ctx.stroke(Face.curve(line), with: .color(.ground), style: StrokeStyle(lineWidth: FaceShape.line * 1.8, lineCap: .round))
            }
        }
        .frame(width: wide * scale, height: height)
        .accessibilityElement().accessibilityLabel("Otho")
    }
}
