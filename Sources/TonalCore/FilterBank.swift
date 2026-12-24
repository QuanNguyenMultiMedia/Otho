import Foundation
import os

/// A chain of stereo biquads, each ear with its own settings, that glides to new ones. Render calls never allocate or block.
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
        current = buffer(capacity * 10); target = buffer(capacity * 10); staged = buffer(capacity * 10)
        state = buffer(capacity * 4)
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        for i in 0..<capacity * 2 { current[i * 5] = 1; target[i * 5] = 1; staged[i * 5] = 1 }
    }

    deinit {
        current.deallocate(); target.deallocate(); staged.deallocate(); state.deallocate(); lock.deallocate()
    }

    /// Any thread but the audio thread.
    func set(_ bands: [Band]) {
        let bands = bands.prefix(capacity).map { ($0.channel, Biquad($0, sampleRate: sampleRate)) }
        os_unfair_lock_lock(lock)
        for i in 0..<capacity {
            for (ear, skipped) in [(0, Channel.right), (1, .left)] {
                let f = i < bands.count && bands[i].0 != skipped ? bands[i].1 : Biquad()
                let p = staged + i * 10 + ear * 5
                p[0] = f.b0; p[1] = f.b1; p[2] = f.b2; p[3] = f.a1; p[4] = f.a2
            }
        }
        hasStaged = true
        os_unfair_lock_unlock(lock)
    }

    /// Before rendering starts, or on the audio thread: jump to the newest settings with clean filter memory.
    func snap() {
        adoptStaged()
        current.update(from: target, count: capacity * 10)
        state.update(repeating: 0, count: capacity * 4)
        gliding = false
        countActive()
    }

    private func adoptStaged() {
        guard os_unfair_lock_trylock(lock) else { return }
        if hasStaged {
            target.update(from: staged, count: capacity * 10)
            hasStaged = false
            gliding = true
        }
        os_unfair_lock_unlock(lock)
        if gliding { countActive() }
    }

    private func isIdentity(_ p: UnsafeMutablePointer<Double>) -> Bool {
        p[0] == 1 && p[1] == p[3] && p[2] == p[4] && p[5] == 1 && p[6] == p[8] && p[7] == p[9]
    }

    private func countActive() {
        active = 0
        for i in 0..<capacity where !isIdentity(current + i * 10) || !isIdentity(target + i * 10) { active = i + 1 }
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
        for i in 0..<active * 10 {
            let d = target[i] - current[i]
            furthest = max(furthest, abs(d))
            current[i] += d * glide
        }
        if furthest < 1e-7 {
            current.update(from: target, count: capacity * 10)
            gliding = false
            countActive()
        }
    }

    @inline(__always)
    private static func audible(_ v: Double) -> Double { abs(v) < 1e-30 ? 0 : v }

    @inline(__always)
    private func run(_ band: Int, _ x: UnsafeMutablePointer<Float>, _ n: Int) {
        let c = current + band * 10, s = state + band * 4
        let b0 = c[0], b1 = c[1], b2 = c[2], a1 = c[3], a2 = c[4]
        let rb0 = c[5], rb1 = c[6], rb2 = c[7], ra1 = c[8], ra2 = c[9]
        var l1 = s[0], l2 = s[1], r1 = s[2], r2 = s[3]
        for i in 0..<n {
            // Transposed direct form II.
            let l = Double(x[2 * i]), r = Double(x[2 * i + 1])
            let yl = b0 * l + l1, yr = rb0 * r + r1
            l1 = b1 * l - a1 * yl + l2; l2 = b2 * l - a2 * yl
            r1 = rb1 * r - ra1 * yr + r2; r2 = rb2 * r - ra2 * yr
            x[2 * i] = Float(yl); x[2 * i + 1] = Float(yr)
        }
        // What rings on after the sound stops ends here: numbers this small slow Intel processors down a lot.
        s[0] = Self.audible(l1); s[1] = Self.audible(l2); s[2] = Self.audible(r1); s[3] = Self.audible(r2)
    }
}
