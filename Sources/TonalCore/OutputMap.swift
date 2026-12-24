import Foundation

/// Where left and right go among an output's channels.
public struct OutputMap: Sendable, Equatable {
    /// Zero-based, as set in Audio MIDI Setup.
    public var left: Int
    public var right: Int
    /// A Multi-Output Device: every pair of channels is another device playing the same sound.
    public var mirrored: Bool

    public init(left: Int = 0, right: Int = 1, mirrored: Bool = false) {
        self.left = left
        self.right = right
        self.mirrored = mirrored
    }

    /// Writes one buffer of `channels` interleaved channels, the first being the output's channel `first` of `total`.
    /// A one-channel output, such as a Bluetooth headset during a call, gets both sides mixed.
    public func write(_ stereo: UnsafePointer<Float>, frames: Int, to out: UnsafeMutablePointer<Float>, channels: Int, first: Int, total: Int) {
        let valid = left >= 0 && right >= 0 && left < total && right < total
        let l = valid ? left : 0, r = valid ? right : 1
        for c in 0..<channels {
            let at = first + c
            if total == 1 {
                for i in 0..<frames { out[i * channels + c] = (stereo[2 * i] + stereo[2 * i + 1]) / 2 }
            } else if mirrored || at == l || at == r {
                // Each device's own channels count from its left one, so a mono device among them doesn't swap the rest.
                let side = mirrored ? (channels > 1 ? c : at) % 2 : at == l ? 0 : 1
                for i in 0..<frames { out[i * channels + c] = stereo[2 * i + side] }
            } else {
                for i in 0..<frames { out[i * channels + c] = 0 }
            }
        }
    }
}
