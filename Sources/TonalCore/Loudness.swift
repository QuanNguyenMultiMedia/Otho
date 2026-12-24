import Foundation

/// What a strip has learnt about how loud its app is; carried across route rebuilds.
public struct LoudnessHistory: Sendable {
    /// Mean K-weighted energy while the app was audible.
    var energy = 0.0
    /// Seconds of audible sound behind `energy`.
    var heard = 0.0

    var lufs: Double { Loudness.lufs(energy) }
}

/// BS.1770 loudness of one stereo stream: a 400 ms reading and a slow average that ignores silence.
struct Loudness {
    static let gate = -50.0
    static let memory = 10.0

    private let k: [Biquad]
    private var s = [Double](repeating: 0, count: 8)
    private let sampleRate: Double
    private(set) var momentaryEnergy = 0.0
    var history = LoudnessHistory()

    static func lufs(_ energy: Double) -> Double { -0.691 + 10 * log10(max(energy, 1e-12)) }
    var momentary: Double { Self.lufs(momentaryEnergy) }

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        k = Biquad.kWeighting(sampleRate: sampleRate)
    }

    mutating func reset() {
        for i in s.indices { s[i] = 0 }
        momentaryEnergy = 0
        history = LoudnessHistory()
    }

    mutating func measure(_ x: UnsafePointer<Float>, frames: Int) {
        guard frames > 0 else { return }
        let f = k[0], g = k[1]
        var sum = 0.0
        s.withUnsafeMutableBufferPointer { s in
            for i in 0..<frames {
                for c in 0..<2 {
                    let v = Double(x[2 * i + c]), o = c * 4
                    let y = f.b0 * v + s[o]
                    s[o] = f.b1 * v - f.a1 * y + s[o + 1]
                    s[o + 1] = f.b2 * v - f.a2 * y
                    let z = g.b0 * y + s[o + 2]
                    s[o + 2] = g.b1 * y - g.a1 * z + s[o + 3]
                    s[o + 3] = g.b2 * y - g.a2 * z
                    sum += z * z
                }
            }
        }
        let energy = sum / Double(frames), seconds = Double(frames) / sampleRate
        momentaryEnergy += (energy - momentaryEnergy) * (1 - exp(-seconds / 0.4))
        // Judged per block, so pauses in speech and the tail after a stop never count as quiet sound.
        guard Self.lufs(energy) > Self.gate else { return }
        // A plain average until `memory` seconds have been heard, then a sliding one.
        history.heard += seconds
        history.energy += (energy - history.energy) * max(seconds / history.heard, 1 - exp(-seconds / Self.memory))
    }
}
