import Foundation

/// How the two channels are placed: balance, mono and crossfeed.
public struct StageSettings: Codable, Hashable, Sendable {
    /// -1 is left only, 1 is right only.
    public var balance = 0.0
    public var mono = false
    /// Lets each ear hear a little of the other channel, as it would from speakers.
    public var crossfeed = false
    public init() {}
}

/// Applies `StageSettings`. Changes ramp over ~30 ms.
struct Stage {
    var settings = StageSettings()
    private let k: Float
    private var left: Float = 1, right: Float = 1, mono: Float = 0, wet: Float = 0

    // The Bauer crossfeed of bs2b (MIT), default setting: 700 Hz, 4.5 dB.
    private let loIn: Float, loBack: Float, hiIn: Float, hiPast: Float, hiBack: Float, makeup: Float
    private var lo: (Float, Float) = (0, 0), hi: (Float, Float) = (0, 0), past: (Float, Float) = (0, 0)

    init(sampleRate: Double) {
        k = Float(1 - exp(-1 / (0.03 * sampleRate)))
        let cut = 700.0, feed = 4.5
        let lowDB = feed * -5 / 6 - 3, highDB = feed / 6 - 3
        let low = pow(10, lowDB / 20), high = 1 - pow(10, highDB / 20)
        let highCut = cut * pow(2, (lowDB - 20 * log10(high)) / 12)
        let x = exp(-2 * .pi * cut / sampleRate), y = exp(-2 * .pi * highCut / sampleRate)
        loIn = Float(low * (1 - x)); loBack = Float(x)
        hiIn = Float(1 - high * (1 - y)); hiPast = Float(-y); hiBack = Float(y)
        makeup = Float(1 / (1 - high + low))
    }

    mutating func reset() { lo = (0, 0); hi = (0, 0); past = (0, 0) }

    private var isIdle: Bool {
        settings == StageSettings() && wet < 1e-4 && mono < 1e-4 && left > 0.9999 && right > 0.9999
    }

    mutating func process(_ x: UnsafeMutablePointer<Float>, frames: Int) {
        guard !isIdle else { reset(); return }
        let toLeft = Float(min(1, 1 - settings.balance)), toRight = Float(min(1, 1 + settings.balance))
        let toMono: Float = settings.mono ? 1 : 0, toWet: Float = settings.crossfeed ? 1 : 0
        for i in 0..<frames {
            left += (toLeft - left) * k; right += (toRight - right) * k
            mono += (toMono - mono) * k; wet += (toWet - wet) * k
            var l = x[2 * i], r = x[2 * i + 1]
            let mid = (l + r) * 0.5
            l += (mid - l) * mono; r += (mid - r) * mono
            lo.0 = loIn * l + loBack * lo.0; lo.1 = loIn * r + loBack * lo.1
            hi.0 = hiIn * l + hiPast * past.0 + hiBack * hi.0; hi.1 = hiIn * r + hiPast * past.1 + hiBack * hi.1
            past = (l, r)
            l += ((hi.0 + lo.1) * makeup - l) * wet; r += ((hi.1 + lo.0) * makeup - r) * wet
            x[2 * i] = l * left; x[2 * i + 1] = r * right
        }
    }
}
