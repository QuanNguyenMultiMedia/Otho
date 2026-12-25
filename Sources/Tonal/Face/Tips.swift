import SwiftUI
import TonalCore

// The first screen, the tip and the thanks, shared by the Mac and iPhone apps.

/// The head with a title and a line: large while Otho introduces itself, small once there is something to do.
struct Greeting: View {
    let title: String
    let line: String
    let isWearing: Bool
    /// The head's height.
    let size: CGFloat
    var isRow = false

    var body: some View {
        let layout = isRow ? AnyLayout(HStackLayout(spacing: Look.near * 1.5)) : AnyLayout(VStackLayout(alignment: .leading, spacing: Look.apart))
        layout {
            Face(wearing: isWearing, isHeard: isWearing, ground: .ground).frame(height: size).nods(at: isWearing).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: isRow ? Look.tight : Look.near) {
                Text(title).font(.otho(isRow ? .lead : .display, bold: true)).lineSpacing(2).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                Text(line).font(.otho(.body)).lineSpacing(4).foregroundStyle(Color.soft)
            }
            .fixedSize(horizontal: false, vertical: true)
            .turns(with: title)
        }
    }
}

struct TipOption: Identifiable, Equatable {
    let id: String
    let price: String
    let amount: Double
}

/// The tips as bells, each as high as its amount.
struct TipSection: View {
    static let purpose = "Tips help me maintain it and pay for the subscriptions, hardware and services that keep it alive."

    var title = "Otho is free"
    var line = Self.purpose
    let options: [TipOption]
    let give: (TipOption) -> Void
    let close: (name: String, action: () -> Void)?
    @State private var isUp = false

    var body: some View {
        let top = options.map(\.amount).max() ?? 1
        VStack(alignment: .leading, spacing: Look.near) {
            VStack(alignment: .leading, spacing: Look.tight) {
                HStack(alignment: .firstTextBaseline, spacing: Look.near) {
                    Text(title).font(.otho(.lead, bold: true)).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    if let close { Button(close.name, action: close.action).buttonStyle(Word(quiet: true)).fixedSize() }
                }
                Text(line).font(.otho(.body)).lineSpacing(4).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true).turns(with: line)
            }
            HStack(alignment: .bottom, spacing: Look.near) {
                ForEach(Array(options.enumerated()), id: \.element.id) { order, option in
                    Button { give(option) } label: { Bell(price: option.price, share: option.amount / top, isUp: isUp, order: order) }
                        .buttonStyle(Press()).accessibilityLabel("Tip \(option.price)")
                }
            }
        }
        .onAppear { isUp = true }
    }

    private struct Bell: View {
        let price: String, share: Double, isUp: Bool, order: Int
        @State private var isOver = false

        var body: some View {
            VStack(spacing: Look.tight) {
                // One round bell for all, as 2 × range fills the frame. A little higher under the pointer.
                ResponseMark(bands: [Band(kind: .peak, frequency: 632, gain: 6, q: 0.4)], range: 3 / (max(share, 0.25) * (isOver ? 1 : 0.88)), color: .signal, line: 0, middle: 1, isForm: true)
                    .frame(height: 72).grows(isUp, order: order * 3)
                    .animation(Motion.swing, value: isOver)
                Text(price).font(.otho(.body, bold: true)).lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
            }
            .contentShape(.rect)
            .onHover { isOver = $0 }
        }
    }
}

/// Red runs out from the head until it fills the place, and the words come up in it.
struct Thanks: View {
    let line: String
    /// The margin the red runs over.
    let margin: CGFloat
    /// The same below it.
    var foot: CGFloat = 0
    let done: () -> Void
    @State private var isIn = false

    var body: some View {
        HStack(spacing: Look.near * 1.5) {
            Face(wearing: true, isHeard: true, ground: .signal, ink: .white).frame(height: Face.size).nods(at: isIn).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Look.tight) {
                Text("Thank you").font(.otho(.display, bold: true)).lineLimit(1).minimumScaleFactor(0.5)
                HStack(alignment: .firstTextBaseline, spacing: Look.near) {
                    Text(line).font(.otho(.body)).lineSpacing(4).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                    Spacer(minLength: 0)
                    Button(action: done) { Text("Done").font(.otho(.body, bold: true)).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press()).fixedSize()
                }
            }
        }
        .foregroundStyle(.white)
        .opacity(isIn ? 1 : 0).animation(.easeOut(duration: 0.25).delay(Motion.isReduced ? 0 : 0.3), value: isIn)
        .padding(.vertical, Look.apart)
        .background { Flood(heard: isIn ? 1 : 0).animation(Motion.flood, value: isIn).ignoresSafeArea().padding(.horizontal, -margin).padding(.bottom, -foot) }
        .onAppear { isIn = true }
    }

    private struct Flood: View, Animatable {
        var heard: Double
        nonisolated var animatableData: Double { get { heard } set { heard = newValue } }

        var body: some View {
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: CurvePlot.ink(size: size, heard: heard, head: UnitPoint(x: 0.16, y: 0.5), off: .ground))
            }
        }
    }
}
