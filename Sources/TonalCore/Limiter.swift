import Foundation

/// Look-ahead limiter: sees a peak 5 ms early and eases the level down in time, so the output never passes
/// `ceiling` and is never bent. Below the ceiling it only delays.
struct Limiter {
    static let ceiling: Float = 0.98

    private let window: Int
    private let delay: UnsafeMutablePointer<Float>
    private let gains: UnsafeMutablePointer<Double>
    /// Sliding minimum of the gain each sample needs: a queue of (sample index, gain), gains rising.
    private let queueIndex: UnsafeMutablePointer<Int>
    private let queueGain: UnsafeMutablePointer<Double>
    private var head = 0, count = 0
    private var n = 0
    private var held = 1.0
    private var sum: Double
    private let release: Double

    init(sampleRate: Double) {
        window = max(Int(sampleRate * 0.005), 8)
        release = 1 - exp(-1 / (0.12 * sampleRate))
        delay = .allocate(capacity: window * 2)
        gains = .allocate(capacity: window)
        queueIndex = .allocate(capacity: window)
        queueGain = .allocate(capacity: window)
        queueIndex.initialize(repeating: 0, count: window)
        queueGain.initialize(repeating: 1, count: window)
        delay.initialize(repeating: 0, count: window * 2)
        gains.initialize(repeating: 1, count: window)
        sum = Double(window)
    }

    func deallocate() {
        delay.deallocate(); gains.deallocate(); queueIndex.deallocate(); queueGain.deallocate()
    }

    /// Frames between a sample going in and coming out.
    var latency: Int { window - 1 }

    mutating func reset() {
        delay.update(repeating: 0, count: window * 2)
        gains.update(repeating: 1, count: window)
        head = 0; count = 0; n = 0; held = 1; sum = Double(window)
    }

    /// Interleaved stereo, in place. Returns how many samples were turned down.
    mutating func process(_ x: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        var limited = 0
        for i in 0..<frames {
            let l = x[2 * i], r = x[2 * i + 1]
            let peak = max(abs(l), abs(r))
            let need = peak > Self.ceiling ? Double(Self.ceiling / peak) : 1
            if count > 0, queueIndex[head] <= n - window { head = (head + 1) % window; count -= 1 }
            while count > 0, queueGain[(head + count - 1) % window] >= need { count -= 1 }
            let tail = (head + count) % window
            queueIndex[tail] = n; queueGain[tail] = need; count += 1
            let least = queueGain[head]
            held = least < held ? least : held + (least - held) * release

            let slot = n % window
            sum += held - gains[slot]
            gains[slot] = held
            delay[2 * slot] = l; delay[2 * slot + 1] = r
            let oldest = (n + 1) % window
            let g = Float(min(sum / Double(window), 1))
            if g < 0.999 { limited += 1 }
            // The clamp only absorbs rounding; the window average already keeps the peak under the ceiling.
            x[2 * i] = min(max(delay[2 * oldest] * g, -1), 1)
            x[2 * i + 1] = min(max(delay[2 * oldest + 1] * g, -1), 1)
            n += 1
        }
        return limited
    }
}
