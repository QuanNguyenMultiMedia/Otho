import Foundation
import os

/// The last second or so of one device's sound, kept by the time it was heard. The microphone, the output and Otho's own
/// microphone each run on their own clock; read by time, they line up whatever their rates.
/// One audio thread writes, another reads. Neither allocates or waits.
public final class TimedRing: @unchecked Sendable {
    /// What was written last: the frame after it, and when that frame is heard.
    private struct Mark { var end = 0, time = 0.0 }

    private static let size = 1 << 17, mask = size - 1
    private static let taps = 32, phases = 256
    public let rate: Double
    private let outRate: Double
    private let ring: UnsafeMutablePointer<Float>
    private let kernel: UnsafeMutablePointer<Float>
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private var shared = Mark()
    // The writer's.
    private var end = 0
    // The reader's.
    private var mark = Mark()
    private var position: Double?
    /// Reads that came before the sound did, since it was last looked at.
    var misses = 0

    /// - Parameter outRate: the rate it is read at.
    public init(rate: Double, outRate: Double) {
        self.rate = rate
        self.outRate = outRate
        ring = .allocate(capacity: Self.size)
        ring.initialize(repeating: 0, count: Self.size)
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        // Windowed sinc, one row for each place between two samples.
        let taps = Self.taps, cutoff = min(1, outRate / rate) * 0.94
        kernel = .allocate(capacity: (Self.phases + 1) * taps)
        for p in 0...Self.phases {
            var sum = 0.0
            var row = [Double](repeating: 0, count: taps)
            for t in 0..<taps {
                let x = Double(t - taps / 2 + 1) - Double(p) / Double(Self.phases)
                let u = x / Double(taps / 2)
                let window = abs(u) < 1 ? 0.42 + 0.5 * cos(.pi * u) + 0.08 * cos(2 * .pi * u) : 0
                row[t] = (x == 0 ? 1 : sin(.pi * cutoff * x) / (.pi * cutoff * x)) * window
                sum += row[t]
            }
            for t in 0..<taps { kernel[p * taps + t] = Float(row[t] / sum) }
        }
    }

    deinit { ring.deallocate(); kernel.deallocate(); lock.deallocate() }

    /// The mean of the first two channels: a microphone on a bigger interface is on one of them.
    /// - Parameter time: when the first frame is heard, in seconds of the Mac's uptime.
    public func write(_ x: UnsafePointer<Float>, channels: Int, frames: Int, at time: TimeInterval) {
        let second = min(channels, 2) - 1
        for i in 0..<frames { ring[(end + i) & Self.mask] = (x[i * channels] + x[i * channels + second]) * 0.5 }
        end += frames
        guard os_unfair_lock_trylock(lock) else { return }
        shared = Mark(end: end, time: time + Double(frames) / rate)
        os_unfair_lock_unlock(lock)
    }

    /// The time up to which there is sound, or nil before the first.
    public var writtenUntil: TimeInterval? {
        fetch()
        return mark.end > 0 ? mark.time : nil
    }

    private func fetch() {
        guard os_unfair_lock_trylock(lock) else { return }
        mark = shared
        os_unfair_lock_unlock(lock)
    }

    /// `frames` of sound heard from `time` on; silence where there is none.
    public func read(_ out: UnsafeMutablePointer<Float>, frames: Int, at time: TimeInterval) {
        fetch()
        guard mark.end > 0 else { out.update(repeating: 0, count: frames); position = nil; return }
        let step = rate / outRate
        let wanted = Double(mark.end) + (time - mark.time) * rate
        // The clocks' readings tremble by a few samples: follow them slowly, and jump only when the sound has.
        var at = position ?? wanted
        if abs(wanted - at) > 0.01 * rate { at = wanted }
        let pace = step + (wanted - at) * 0.15 / Double(frames)
        let taps = Self.taps, first = mark.end - Self.size + 8192
        var missed = false
        for i in 0..<frames {
            let whole = Int(at.rounded(.down)), start = whole - taps / 2 + 1
            if start < max(first, 0) || start + taps > mark.end { out[i] = 0; missed = missed || start + taps > mark.end } else {
                let row = kernel + Int(((at - Double(whole)) * Double(Self.phases)).rounded()) * taps
                var sum: Float = 0
                for t in 0..<taps { sum += ring[(start + t) & Self.mask] * row[t] }
                out[i] = sum
            }
            at += pace
        }
        if missed { misses += 1 }
        position = at
    }
}
