import Foundation
import os

/// A chain of stereo biquads that glides to new settings. Render calls never allocate or block.
///
/// Coefficients move in small steps towards their targets. Every step is a mix of two stable filters, and the
/// stable region for (a1, a2) is convex, so the filters in between are stable too. Unused slots hold the identity
/// filter, so adding, removing or bypassing bands glides the same way.
final class FilterBank {
    private static let step = 8
    let capacity: Int
    private let current: UnsafeMutablePointer<Double>
    private let target: UnsafeMutablePointer<Double>
    private let staged: UnsafeMutablePointer<Double>
    private let state: UnsafeMutablePointer<Double>
    private var hasStaged = false
    private var gliding = false
    private var active = 0
    private let glide: Double
    private let sampleRate: Double
    private let lock: UnsafeMutablePointer<os_unfair_lock>

    init(capacity: Int, sampleRate: Double) {
        self.capacity = capacity
        self.sampleRate = sampleRate
        glide = 1 - exp(-Double(Self.step) / (0.015 * sampleRate))
        func buffer(_ n: Int) -> UnsafeMutablePointer<Double> {
            let p = UnsafeMutablePointer<Double>.allocate(capacity: n)
            p.initialize(repeating: 0, count: n)
            return p
        }
        current = buffer(capacity * 5); target = buffer(capacity * 5); staged = buffer(capacity * 5)
        state = buffer(capacity * 4)
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        for i in 0..<capacity { current[i * 5] = 1; target[i * 5] = 1; staged[i * 5] = 1 }
    }

    deinit {
        current.deallocate(); target.deallocate(); staged.deallocate(); state.deallocate(); lock.deallocate()
    }

    /// Any thread but the audio thread.
    func set(_ bands: [Band]) {
        let filters = bands.prefix(capacity).map { Biquad($0, sampleRate: sampleRate) }
        os_unfair_lock_lock(lock)
        for i in 0..<capacity {
            let f = i < filters.count ? filters[i] : Biquad()
            let p = staged + i * 5
            p[0] = f.b0; p[1] = f.b1; p[2] = f.b2; p[3] = f.a1; p[4] = f.a2
        }
        hasStaged = true
        os_unfair_lock_unlock(lock)
    }

    /// Before rendering starts, or on the audio thread: jump to the newest settings with clean filter memory.
    func snap() {
        adoptStaged()
        current.update(from: target, count: capacity * 5)
        state.update(repeating: 0, count: capacity * 4)
        gliding = false
        countActive()
    }

    private func adoptStaged() {
        guard os_unfair_lock_trylock(lock) else { return }
        if hasStaged {
            target.update(from: staged, count: capacity * 5)
            hasStaged = false
            gliding = true
        }
        os_unfair_lock_unlock(lock)
        if gliding { countActive() }
    }

    private func isIdentity(_ p: UnsafeMutablePointer<Double>) -> Bool {
        p[0] == 1 && p[1] == p[3] && p[2] == p[4]
    }

    private func countActive() {
        active = 0
        for i in 0..<capacity where !isIdentity(current + i * 5) || !isIdentity(target + i * 5) { active = i + 1 }
    }

    /// Interleaved stereo, in place.
    func process(_ x: UnsafeMutablePointer<Float>, frames: Int) {
        adoptStaged()
        guard active > 0 else { gliding = false; return }
        var start = 0
        while start < frames {
            let n = gliding ? min(Self.step, frames - start) : frames - start
            if gliding { advance() }
            for b in 0..<active { run(b, x + 2 * start, n) }
            start += n
        }
    }

    private func advance() {
        var furthest = 0.0
        for i in 0..<active * 5 {
            let d = target[i] - current[i]
            furthest = max(furthest, abs(d))
            current[i] += d * glide
        }
        if furthest < 1e-7 {
            current.update(from: target, count: capacity * 5)
            gliding = false
            countActive()
        }
    }

    @inline(__always)
    private func run(_ band: Int, _ x: UnsafeMutablePointer<Float>, _ n: Int) {
        let c = current + band * 5, s = state + band * 4
        let b0 = c[0], b1 = c[1], b2 = c[2], a1 = c[3], a2 = c[4]
        var l1 = s[0], l2 = s[1], r1 = s[2], r2 = s[3]
        for i in 0..<n {
            // Transposed direct form II.
            let l = Double(x[2 * i]), r = Double(x[2 * i + 1])
            let yl = b0 * l + l1, yr = b0 * r + r1
            l1 = b1 * l - a1 * yl + l2; l2 = b2 * l - a2 * yl
            r1 = b1 * r - a1 * yr + r2; r2 = b2 * r - a2 * yr
            x[2 * i] = Float(yl); x[2 * i + 1] = Float(yr)
        }
        s[0] = l1; s[1] = l2; s[2] = r1; s[3] = r2
    }
}
