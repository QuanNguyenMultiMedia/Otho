import Accelerate
import Foundation

/// The last few thousand output samples, written by the audio thread and read by the panel. A torn read costs
/// one slightly wrong animation frame, so there is no lock.
public final class SpectrumTap: @unchecked Sendable {
    static let size = 4096
    private let ring: UnsafeMutablePointer<Float>
    private var position = 0

    init() {
        ring = .allocate(capacity: Self.size)
        ring.initialize(repeating: 0, count: Self.size)
    }
    deinit { ring.deallocate() }

    func write(_ x: UnsafePointer<Float>, frames: Int) {
        var p = position
        for i in 0..<frames {
            ring[p] = (x[2 * i] + x[2 * i + 1]) * 0.5
            p = (p + 1) & (Self.size - 1)
        }
        position = p
    }

    func read(into out: inout [Float]) {
        let p = position
        for i in 0..<Self.size { out[i] = ring[(p + i) & (Self.size - 1)] }
    }
}

/// Turns the tap into band levels (0…1) spaced evenly in octaves from 20 Hz to 20 kHz.
public final class SpectrumAnalyzer {
    public static let points = 72
    static let floor = -78.0
    static let top = -12.0

    private let fft = vDSP.FFT(log2n: 12, radix: .radix2, ofType: DSPSplitComplex.self)!
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: SpectrumTap.size, isHalfWindow: false)
    private var samples = [Float](repeating: 0, count: SpectrumTap.size)
    private var windowed = [Float](repeating: 0, count: SpectrumTap.size)
    private var real = [Float](repeating: 0, count: SpectrumTap.size / 2)
    private var imag = [Float](repeating: 0, count: SpectrumTap.size / 2)
    private var levels = [Double](repeating: 0, count: SpectrumAnalyzer.points)
    private var lastUpdate: TimeInterval?

    public init() {}

    /// Rises at once, falls over about a third of a second.
    public func update(from tap: SpectrumTap, sampleRate: Double, at time: TimeInterval) -> [Double] {
        let dt = min(max(time - (lastUpdate ?? time), 0), 1)
        lastUpdate = time
        tap.read(into: &samples)
        vDSP.multiply(samples, window, result: &windowed)
        real.withUnsafeMutableBufferPointer { r in
            imag.withUnsafeMutableBufferPointer { m in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: m.baseAddress!)
                windowed.withUnsafeBytes {
                    vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(SpectrumTap.size / 2))
                }
                fft.forward(input: split, output: &split)
            }
        }
        let bin = sampleRate / Double(SpectrumTap.size), last = SpectrumTap.size / 2 - 1
        let fall = exp(-dt / 0.15)
        for i in 0..<Self.points {
            let lo = 20 * pow(1000, (Double(i) - 0.5) / Double(Self.points - 1)) / bin
            let hi = 20 * pow(1000, (Double(i) + 0.5) / Double(Self.points - 1)) / bin
            var power = 0.0
            if hi - lo < 1 {
                // Low bands are narrower than a bin: read between the two nearest bins.
                let c = min(max((lo + hi) / 2, 1), Double(last - 1)), a = Int(c), t = c - Double(a)
                power = (energy(a) * (1 - t) + energy(a + 1) * t) * (hi - lo)
            } else {
                for b in max(Int(lo.rounded()), 1)...min(max(Int(hi.rounded()), 1), last) { power += energy(b) }
            }
            // vDSP's real FFT is doubled and a Hann window halves the amplitude: a full-scale sine reads 0 dB.
            let db = 10 * log10(max(power / pow(Double(SpectrumTap.size) / 2, 2), 1e-12))
            let level = min(max((db - Self.floor) / (Self.top - Self.floor), 0), 1)
            levels[i] = max(level, levels[i] * fall)
        }
        return levels
    }

    private func energy(_ bin: Int) -> Double { Double(real[bin] * real[bin] + imag[bin] * imag[bin]) }
}
