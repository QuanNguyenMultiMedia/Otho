import Foundation

/// When to try a route again after it failed. Every try mutes the apps for a few seconds, so the waits grow and the
/// tries end: an output that never plays must not keep cutting the sound.
public struct RouteRetry: Equatable, Sendable {
    /// Right after login coreaudiod can take about 90 s to run a new route. The waits before the last try add up to 150 s.
    static let limit = 9

    public private(set) var failures = 0
    public init() {}

    public var gaveUp: Bool { failures >= Self.limit }
    /// Seconds before the next try: 2, 4, 8, 16, then 30.
    public var delay: TimeInterval { min(2 * pow(2, Double(max(failures - 1, 0))), 30) }

    public mutating func failed() { failures = min(failures + 1, Self.limit) }
}
