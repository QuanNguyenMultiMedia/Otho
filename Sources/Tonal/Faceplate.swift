import AppKit
import SwiftUI

// The panel is the front of a hi-fi receiver: a matte faceplate, a black dial glass, round keys, one signal orange.
// Orange always means "in the sound path": the curve, the needle, the key that is on.

extension Color {
    static let signal = Color(red: 1, green: 0.36, blue: 0.11)
    static let glass = Color(red: 0.043, green: 0.043, blue: 0.04)
    static let print = Color(red: 0.95, green: 0.94, blue: 0.91)

    static let faceplate = pair(light: 0xE3E1DB, dark: 0x2A2927)
    static let ink = pair(light: 0x1B1A18, dark: 0xEDEBE5)
    static let inkSoft = pair(light: 0x5B5852, dark: 0xA8A49B)
    static let keyTop = pair(light: 0xFAF9F6, dark: 0x4C4A46)
    static let keyBottom = pair(light: 0xDAD7D0, dark: 0x393835)
    static let groove = pair(light: 0xB9B5AC, dark: 0x141413)
    static let seamDark = pair(light: 0xC6C3BB, dark: 0x1B1A19)
    static let seamLight = pair(light: 0xF4F3EF, dark: 0x3A3936)
    static let alarm = pair(light: 0xB3200F, dark: 0xFF7A66)

    private static func pair(light: UInt32, dark: UInt32) -> Color {
        func color(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(dark) : color(light) })
    }
}

extension Font {
    static func plate(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .custom("Helvetica Neue", size: size).weight(weight) }
}

enum Plate {
    static let width: CGFloat = 400
    static let radius: CGFloat = 16
    /// The glass sits closer to the edge than everything printed on the plate.
    static let glassInset: CGFloat = 10
    static let inset: CGFloat = 22
}

/// The black dial glass. Always dark, whatever the Mac's appearance.
struct Glass<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, Plate.inset - Plate.glassInset)
            .frame(maxWidth: .infinity)
            .foregroundStyle(Color.print)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.glass)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.black, lineWidth: 1))
            }
            // The lip of the cut-out catches the light along its lower edge.
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.seamLight).offset(y: 1))
            .environment(\.colorScheme, .dark)
    }
}

/// A line pressed into the plate.
struct Seam: View {
    var axis: Axis = .horizontal

    var body: some View {
        if axis == .horizontal {
            VStack(spacing: 0) { Color.seamDark.frame(height: 1); Color.seamLight.frame(height: 1) }
        } else {
            HStack(spacing: 0) { Color.seamDark.frame(width: 1); Color.seamLight.frame(width: 1) }
        }
    }
}

/// The surface every key shares: lit from above, lower when pressed.
struct KeySurface<S: InsettableShape>: View {
    let shape: S
    var isOn = false
    var isPressed = false

    var body: some View {
        shape
            .fill(isOn ? AnyShapeStyle(Color.signal) : AnyShapeStyle(LinearGradient(colors: isPressed ? [.keyBottom, .keyBottom] : [.keyTop, .keyBottom], startPoint: .top, endPoint: .bottom)))
            .overlay(shape.strokeBorder(.white.opacity(isOn ? 0.25 : 0.12), lineWidth: 1))
            .background(shape.inset(by: -1.5).fill(Color.groove))
            .background(shape.fill(.black.opacity(isPressed ? 0 : 0.32)).offset(y: 3).blur(radius: 2))
    }
}

/// A round key with its name printed under it.
struct RoundKey: View {
    let name: String
    var isOn = false
    var isPressed = false

    var body: some View {
        VStack(spacing: 10) {
            KeySurface(shape: Circle(), isOn: isOn, isPressed: isPressed).frame(width: 34, height: 34).scaleEffect(isPressed ? 0.95 : 1)
            Text(name).font(.plate(11)).foregroundStyle(Color.ink).fixedSize()
        }
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.08), value: isPressed)
    }
}

struct RoundKeyStyle: ButtonStyle {
    let name: String
    var isOn = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        RoundKey(name: name, isOn: isOn, isPressed: configuration.isPressed).opacity(isEnabled ? 1 : 0.4)
    }
}

/// A flat key for a named action.
struct BarKeyStyle: ButtonStyle {
    var isOn = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.plate(12, .medium)).lineLimit(1)
            .foregroundStyle(isOn ? Color.glass : Color.ink)
            .padding(.horizontal, 12).frame(minHeight: 26)
            .background(KeySurface(shape: RoundedRectangle(cornerRadius: 5, style: .continuous), isOn: isOn, isPressed: configuration.isPressed))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// Words on the plate or the glass that act when clicked.
struct PrintStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View { Print(configuration: configuration).opacity(isEnabled ? 1 : 0.4) }

    private struct Print: View {
        let configuration: Configuration
        @State private var isOver = false

        var body: some View {
            configuration.label.contentShape(Rectangle())
                .opacity(configuration.isPressed ? 0.5 : isOver ? 0.75 : 1)
                .onHover { isOver = $0 }
        }
    }
}

/// A small slide switch. Ink when on, so orange stays with the sound.
struct SlideSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                configuration.label.font(.plate(12)).foregroundStyle(Color.ink).lineLimit(1)
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(configuration.isOn ? Color.ink : Color.groove)
                    .frame(width: 28, height: 16)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(configuration.isOn ? Color.faceplate : Color.keyTop).frame(width: 12, height: 12).padding(2)
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.12), value: configuration.isOn)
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

/// A mixer fader: a groove, a mark at the rest point, and a cap.
struct Fader: View {
    let name: String
    @Binding var value: Double
    var travel = Travel.volume
    /// Where on the cap it was taken, so it doesn't jump to the pointer.
    @State private var grip: CGFloat?

    private let cap = CGSize(width: 12, height: 20)

    var body: some View {
        GeometryReader { geo in
            let run = geo.size.width - cap.width
            let x = cap.width / 2 + run * travel.fraction(value), mid = geo.size.height / 2
            ZStack {
                Capsule().fill(Color.groove).frame(height: 3).position(x: geo.size.width / 2, y: mid)
                Rectangle().fill(Color.inkSoft).frame(width: 1, height: cap.height - 6)
                    .position(x: cap.width / 2 + run * travel.fraction(travel.rest), y: mid)
                KeySurface(shape: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .overlay(Rectangle().fill(Color.ink).frame(width: 1.5, height: cap.height - 8))
                    .frame(width: cap.width, height: cap.height)
                    .position(x: x, y: mid)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let held = grip ?? (abs(drag.startLocation.x - x) <= cap.width ? x - drag.startLocation.x : 0)
                    grip = held
                    travel.set($value, to: travel.value(at: (drag.location.x + held - cap.width / 2) / max(run, 1)))
                }
                .onEnded { _ in grip = nil })
        }
        .frame(height: cap.height + 4)
        .slides(name, $value, travel)
    }
}

/// The volume knob: up or right turns it up. Full volume points straight up.
struct Knob: View {
    let name: String
    @Binding var value: Double
    private let travel = Travel.volume
    @State private var start: Double?

    private let size: CGFloat = 84
    private let sweep = 270.0

    var body: some View {
        ZStack {
            ForEach(0...20, id: \.self) { i in
                let isMain = i % 10 == 0
                Rectangle().fill(isMain ? Color.ink : Color.inkSoft.opacity(0.7))
                    .frame(width: isMain ? 1.5 : 1, height: isMain ? 6 : 4)
                    .frame(height: size, alignment: .top)
                    .rotationEffect(.degrees(sweep * (Double(i) / 20 - 0.5)))
            }
            KeySurface(shape: Circle()).padding(11)
            Circle().fill(LinearGradient(colors: [.keyBottom, .keyTop], startPoint: .top, endPoint: .bottom)).padding(17)
            RoundedRectangle(cornerRadius: 1).fill(Color.signal).frame(width: 3, height: 13)
                .frame(height: size - 38, alignment: .top)
                .rotationEffect(.degrees(sweep * (travel.fraction(value) - 0.5)))
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { drag in
                let from = start ?? value
                start = from
                travel.set($value, to: from + (drag.translation.width - drag.translation.height) / (size * 2) * (travel.range.upperBound - travel.range.lowerBound))
            }
            .onEnded { _ in start = nil })
        .onTapGesture(count: 2) { value = travel.rest }
        .slides(name, $value, travel)
    }
}

/// A menu that shows as print, with a small chevron.
struct PrintMenu<Items: View>: View {
    let title: String
    var font = Font.plate(12, .medium)
    @ViewBuilder let items: Items

    var body: some View {
        Menu { items } label: {
            HStack(spacing: 6) {
                Text(title).font(font).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).opacity(0.6).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(PrintStyle()).menuIndicator(.hidden)
    }
}

/// A text field as a ruled line.
struct RuledField: ViewModifier {
    let rule: Color

    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).padding(.bottom, 4)
            .overlay(alignment: .bottom) { rule.frame(height: 1) }
    }
}

extension View {
    func ruled(_ rule: Color) -> some View { modifier(RuledField(rule: rule)) }
}
