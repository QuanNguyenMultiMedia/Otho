import AppKit
import SwiftUI

// One red shape on an empty field, dots for what can be held, words for what can be pressed.
// Red always means "in the sound": the curve, the head, the choice that is heard.

extension Color {
    static let signal = pair(light: 0xE8272B, dark: 0xF53B3D)
    static let ground = pair(light: 0xFFFFFF, dark: 0x0E0E0E)
    static let ink = pair(light: 0x111111, dark: 0xFFFFFF)
    static let soft = pair(light: 0x6B6B6B, dark: 0x9E9E9E)
    /// Tracks, and shapes that are out of the sound.
    static let off = pair(light: 0xCCCCCC, dark: 0x4D4D4D)
    static let alarm = pair(light: 0xB3200F, dark: 0xFF7A66)

    private static func pair(light: UInt32, dark: UInt32) -> Color {
        func color(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(dark) : color(light) })
    }
}

extension Font {
    static func otho(_ size: CGFloat, bold: Bool = false) -> Font { .custom(bold ? "HiraginoSans-W6" : "HiraginoSans-W3", fixedSize: size) }
}

/// The panel's one rhythm: `tight` inside a thing, `near` between things that belong together, `apart` between groups.
enum Look {
    static let width: CGFloat = 400
    static let radius: CGFloat = 16
    static let inset: CGFloat = 24
    static let tight: CGFloat = 8
    static let near: CGFloat = 12
    static let apart: CGFloat = 32
}

/// A word that acts when clicked. Red while it is the choice.
struct Word: ButtonStyle {
    var chosen = false

    func makeBody(configuration: Configuration) -> some View {
        Press().makeBody(configuration: configuration)
            .font(.otho(13, bold: chosen)).lineLimit(1).foregroundStyle(chosen ? Color.signal : Color.ink)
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

/// A small switch. Ink when on, so red stays with the sound.
struct SlideSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: Look.tight) {
                configuration.label.font(.otho(12)).foregroundStyle(Color.ink).lineLimit(1)
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 8)
                    .fill(configuration.isOn ? Color.ink : Color.off)
                    .frame(width: 28, height: 16)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) { Circle().fill(Color.ground).padding(3) }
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
                Rectangle().fill(Color.off).frame(height: 2).position(x: geo.size.width / 2, y: mid)
                Rectangle().fill(Color.ink).frame(width: abs(x - from), height: 2).position(x: (x + from) / 2, y: mid)
                if abs(x - rest) > dot / 2 + 2 { Rectangle().fill(Color.soft).frame(width: 1.5, height: 8).position(x: rest, y: mid) }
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
    var font = Font.otho(13)
    @ViewBuilder let items: Items

    var body: some View {
        Menu { items } label: {
            HStack(spacing: 6) {
                Text(title).font(font).lineLimit(1)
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
