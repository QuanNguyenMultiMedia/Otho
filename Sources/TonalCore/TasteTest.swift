import Foundation

/// Builds a personal curve from blind A/B choices on whatever is playing. Each region starts with a wide choice
/// (more or less of it) and halves the step after every answer.
public struct TasteTest: Equatable, Sendable {
    public enum Side: Sendable {
        case a, b
        public var other: Side { self == .a ? .b : .a }
    }

    public struct Region: Equatable, Sendable {
        public let name: String
        let kind: FilterKind
        let frequency: Double
        let q: Double
    }

    public static let regions = [
        Region(name: "Bass", kind: .lowShelf, frequency: 110, q: 0.7),
        Region(name: "Warmth", kind: .peak, frequency: 350, q: 0.8),
        Region(name: "Presence", kind: .peak, frequency: 2800, q: 0.8),
        Region(name: "Treble", kind: .highShelf, frequency: 8000, q: 0.7),
    ]
    static let steps = [3.0, 1.5, 0.75]

    public private(set) var region = 0
    private var round = 0
    private var gains = [Double](repeating: 0, count: TasteTest.regions.count)
    /// Which side has more of the region; drawn anew for every choice.
    private var moreIsA: Bool

    public init(moreIsA: Bool = .random()) { self.moreIsA = moreIsA }

    public var isFinished: Bool { region >= Self.regions.count }

    private func bands(_ gains: [Double]) -> [Band] {
        zip(Self.regions, gains).map { Band(kind: $0.kind, frequency: $0.frequency, gain: $1, q: $0.q) }
    }

    /// The candidate a side plays.
    public func bands(_ side: Side) -> [Band] {
        guard !isFinished else { return result }
        var g = gains
        g[region] += (side == .a) == moreIsA ? Self.steps[round] : -Self.steps[round]
        return bands(g)
    }

    /// The curve so far.
    public var result: [Band] { bands(gains) }

    /// `nil` means both sound the same: the region is settled where it is.
    public mutating func choose(_ side: Side?, nextMoreIsA: Bool = .random()) {
        guard !isFinished else { return }
        if let side {
            gains[region] += ((side == .a) == moreIsA ? 1 : -1) * Self.steps[round]
            round += 1
        }
        if side == nil || round == Self.steps.count { region += 1; round = 0 }
        moreIsA = nextMoreIsA
    }
}
