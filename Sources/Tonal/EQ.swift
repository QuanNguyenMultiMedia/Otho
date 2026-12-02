import Foundation
import os

enum FilterKind: String, Codable, CaseIterable {
    case peak = "PK", lowShelf = "LSC", highShelf = "HSC"
}

struct Band: Codable, Hashable, Identifiable {
    var id = UUID()
    var kind: FilterKind
    var frequency: Double
    var gain: Double
    var q: Double
}

struct Preset: Codable, Hashable, Identifiable {
    var id: String { name }
    var name: String
    var preamp: Double
    var bands: [Band]

    static let graphicFrequencies: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    static func graphic(_ name: String, _ gains: [Double]) -> Preset {
        let bands = zip(graphicFrequencies, gains).enumerated().map { i, pair in
            Band(kind: i == 0 ? .lowShelf : i == 9 ? .highShelf : .peak, frequency: pair.0, gain: pair.1, q: 1.0)
        }
        return Preset(name: name, preamp: -max(0, gains.max() ?? 0), bands: bands)
    }

    static let builtIn: [Preset] = [
        graphic("Flat", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        graphic("Bass", [6, 5, 3.5, 1.5, 0, 0, 0, 0, 0, 0]),
        graphic("Voice", [-4, -3, -1, 0, 1.5, 3, 3.5, 2.5, 0, -1]),
        graphic("Treble", [0, 0, 0, 0, 0, 0.5, 2, 3.5, 4.5, 5]),
        graphic("Loudness", [5, 3.5, 1, 0, -1, 0, 0, 1, 3, 4]),
        graphic("Night", [-6, -4, -2, 0, 1, 2, 2, 0, -2, -4]),
    ]

    /// Parses AutoEQ / Equalizer APO "ParametricEQ.txt".
    static func parseAutoEQ(_ text: String, name: String) -> Preset? {
        var preamp = 0.0
        var bands: [Band] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let parts = line.split(separator: " ").map(String.init)
            if line.lowercased().hasPrefix("preamp:"), parts.count >= 2, let v = Double(parts[1]) {
                preamp = v
                continue
            }
            guard line.hasPrefix("Filter"), parts.contains("ON") else { continue }
            func value(after key: String) -> Double? {
                guard let i = parts.firstIndex(of: key), i + 1 < parts.count else { return nil }
                return Double(parts[i + 1])
            }
            let kind: FilterKind
            if parts.contains("LSC") || parts.contains("LS") { kind = .lowShelf }
            else if parts.contains("HSC") || parts.contains("HS") { kind = .highShelf }
            else if parts.contains("PK") || parts.contains("PEQ") { kind = .peak }
            else { continue }
            guard let fc = value(after: "Fc"), let gain = value(after: "Gain") else { continue }
            bands.append(Band(kind: kind, frequency: fc, gain: gain, q: value(after: "Q") ?? 0.707))
        }
        guard !bands.isEmpty else { return nil }
        return Preset(name: name, preamp: preamp, bands: Array(bands.prefix(DSP.maxBands)))
    }
}

/// RBJ cookbook biquad, normalised so a0 == 1.
struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

    init() {}

    init(_ band: Band, sampleRate: Double) {
        let f = min(band.frequency, sampleRate * 0.45)
        let A = pow(10, band.gain / 40)
        let w = 2 * Double.pi * f / sampleRate
        let cw = cos(w), sw = sin(w)
        let alpha = sw / (2 * max(band.q, 0.05))
        var a0 = 1.0
        switch band.kind {
        case .peak:
            b0 = 1 + alpha * A; b1 = -2 * cw; b2 = 1 - alpha * A
            a0 = 1 + alpha / A; a1 = -2 * cw; a2 = 1 - alpha / A
        case .lowShelf:
            let s = 2 * sqrt(A) * alpha
            b0 = A * ((A + 1) - (A - 1) * cw + s); b1 = 2 * A * ((A - 1) - (A + 1) * cw); b2 = A * ((A + 1) - (A - 1) * cw - s)
            a0 = (A + 1) + (A - 1) * cw + s; a1 = -2 * ((A - 1) + (A + 1) * cw); a2 = (A + 1) + (A - 1) * cw - s
        case .highShelf:
            let s = 2 * sqrt(A) * alpha
            b0 = A * ((A + 1) + (A - 1) * cw + s); b1 = -2 * A * ((A - 1) + (A + 1) * cw); b2 = A * ((A + 1) + (A - 1) * cw - s)
            a0 = (A + 1) - (A - 1) * cw + s; a1 = 2 * ((A - 1) - (A + 1) * cw); a2 = (A + 1) - (A - 1) * cw - s
        }
        b0 /= a0; b1 /= a0; b2 /= a0; a1 /= a0; a2 /= a0
    }

    /// Magnitude response in dB at `freq`.
    func response(at freq: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * freq / sampleRate
        let c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w)
        let nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2)
        let dr = 1 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2)
        return 10 * log10((nr * nr + ni * ni) / (dr * dr + di * di))
    }
}

/// Real-time state shared with the IOProc. Fixed-size buffers: the render path never allocates.
final class DSP {
    static let maxBands = 10
    static let maxTaps = 64

    let coeffs = UnsafeMutablePointer<Float>.allocate(capacity: maxBands * 5)
    /// EQ changes are staged here and copied into `coeffs` by the audio thread at the top of a callback, so it
    /// never runs a half-written coefficient set (a torn biquad can go unstable and fault the output).
    private let pendingCoeffs = UnsafeMutablePointer<Float>.allocate(capacity: maxBands * 5)
    private var pendingBandCount = 0
    private var pendingPreamp: Float = 1
    private var hasPending = false
    private let pendingLock: UnsafeMutablePointer<os_unfair_lock> = {
        let l = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        l.initialize(to: os_unfair_lock())
        return l
    }()
    let state = UnsafeMutablePointer<Float>.allocate(capacity: maxBands * 4)
    let gains = UnsafeMutablePointer<Float>.allocate(capacity: maxTaps)
    let scratch = UnsafeMutablePointer<Float>.allocate(capacity: 16384 * 2)
    var bandCount = 0
    var preamp: Float = 1
    var enabled = true
    var tapCount = 0
    /// Latched on any glitch (NaN/inf in the signal). Output stays silent until the route is rebuilt by the user.
    var faulted = false
    // Diagnostics written by the audio thread, read and reset by the main thread once a second.
    var nanEvents = 0
    var clipSamples = 0
    var callbacks = 0
    var peak: Float = 0
    var shortBuffers = 0
    var master: Float = 1
    /// 1 while running, 0 to fade out before the route is torn down. Every level change ramps over ~30 ms.
    var fadeTarget: Float = 1
    private(set) var level: Float = 0
    let currentGains = UnsafeMutablePointer<Float>.allocate(capacity: maxTaps)
    private var outGain: Float = 0
    private var smoothing: Float = 1 - exp(-1 / (0.03 * 48000))

    init() {
        coeffs.initialize(repeating: 0, count: Self.maxBands * 5)
        pendingCoeffs.initialize(repeating: 0, count: Self.maxBands * 5)
        state.initialize(repeating: 0, count: Self.maxBands * 4)
        gains.initialize(repeating: 1, count: Self.maxTaps)
        currentGains.initialize(repeating: 0, count: Self.maxTaps)
    }

    func load(preamp db: Double, bands: [Band], sampleRate: Double) {
        let active = Array(bands.prefix(Self.maxBands))
        os_unfair_lock_lock(pendingLock)
        for (i, band) in active.enumerated() {
            let q = Biquad(band, sampleRate: sampleRate)
            let base = i * 5
            pendingCoeffs[base] = Float(q.b0); pendingCoeffs[base + 1] = Float(q.b1); pendingCoeffs[base + 2] = Float(q.b2)
            pendingCoeffs[base + 3] = Float(q.a1); pendingCoeffs[base + 4] = Float(q.a2)
        }
        pendingBandCount = active.count
        pendingPreamp = Float(pow(10, db / 20))
        hasPending = true
        os_unfair_lock_unlock(pendingLock)
    }

    /// Audio thread: adopt staged coefficients if the writer isn't mid-update; never blocks.
    @inline(__always)
    private func adoptPending() {
        guard os_unfair_lock_trylock(pendingLock) else { return }
        if hasPending {
            coeffs.update(from: pendingCoeffs, count: Self.maxBands * 5)
            bandCount = pendingBandCount
            preamp = pendingPreamp
            hasPending = false
        }
        os_unfair_lock_unlock(pendingLock)
    }

    /// Engine queue, before the IOProc starts: smoothing follows the route's real sample rate.
    func setSampleRate(_ rate: Double) { smoothing = Float(1 - exp(-1 / (0.03 * rate))) }

    /// Called when a new route starts: silence, fresh filter memory, then ramp in.
    func resetForStart() {
        level = 0
        outGain = 0
        fadeTarget = 1
        faulted = false
        state.update(repeating: 0, count: Self.maxBands * 4)
        currentGains.update(repeating: 0, count: Self.maxTaps)
    }

    /// Per-sample one-pole ramp of the tap gains, so app-volume moves never step.
    @inline(__always)
    func stepGain(_ tap: Int) -> Float {
        currentGains[tap] += (gains[tap] - currentGains[tap]) * smoothing
        return currentGains[tap]
    }

    /// Processes interleaved stereo in `scratch` in place.
    @inline(__always)
    func process(frames: Int) {
        adoptPending()
        let n = bandCount
        let usesEQ = enabled
        let target: Float = (usesEQ ? preamp * master : master)
        let k = smoothing
        for i in 0..<frames {
            outGain += (target - outGain) * k
            level += (fadeTarget - level) * k
            let pre = outGain * level
            var l = scratch[2 * i] * pre
            var r = scratch[2 * i + 1] * pre
            if usesEQ {
                for b in 0..<n {
                    let c = coeffs + b * 5
                    let s = state + b * 4
                    // Transposed direct form II, one pair of state slots per channel.
                    let yl = c[0] * l + s[0]
                    s[0] = c[1] * l - c[3] * yl + s[1]
                    s[1] = c[2] * l - c[4] * yl
                    l = yl
                    let yr = c[0] * r + s[2]
                    s[2] = c[1] * r - c[3] * yr + s[3]
                    s[3] = c[2] * r - c[4] * yr
                    r = yr
                }
            }
            // A filter that blew up (NaN/inf) must never reach the ears: silence it and clear its memory.
            if !l.isFinite || !r.isFinite {
                state.update(repeating: 0, count: Self.maxBands * 4)
                nanEvents += 1
                faulted = true
            }
            if faulted { l = 0; r = 0 }
            let a = max(abs(l), abs(r))
            if a > peak { peak = a }
            if a > 0.9 { clipSamples += 1 }
            scratch[2 * i] = softClip(l)
            scratch[2 * i + 1] = softClip(r)
        }
    }

    /// Transparent below 0.9, smooth knee to ±1 above: boosts never crack.
    @inline(__always)
    private func softClip(_ x: Float) -> Float {
        let a = abs(x)
        guard a > 0.9 else { return x }
        let over = (a - 0.9) / 0.1
        let y = 0.9 + 0.1 * (over / (1 + over))
        return x < 0 ? -y : y
    }
}
