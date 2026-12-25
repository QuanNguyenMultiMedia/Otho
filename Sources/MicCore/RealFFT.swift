import Accelerate

/// Forward and back between `size` samples and `size / 2 + 1` bins, without allocating.
final class RealFFT {
    let size: Int, bins: Int
    private let setup: FFTSetup
    private let log2n: vDSP_Length
    private var packed: DSPSplitComplex

    init(size: Int) {
        self.size = size
        bins = size / 2 + 1
        log2n = vDSP_Length(size.trailingZeroBitCount)
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        packed = Self.split(size / 2)
    }

    deinit { vDSP_destroy_fftsetup(setup); Self.free(packed) }

    static func split(_ count: Int) -> DSPSplitComplex {
        let s = DSPSplitComplex(realp: .allocate(capacity: count), imagp: .allocate(capacity: count))
        s.realp.initialize(repeating: 0, count: count); s.imagp.initialize(repeating: 0, count: count)
        return s
    }
    static func free(_ s: DSPSplitComplex) { s.realp.deallocate(); s.imagp.deallocate() }

    func forward(_ x: UnsafePointer<Float>, _ out: DSPSplitComplex) {
        let half = size / 2
        x.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &packed, 1, vDSP_Length(half)) }
        vDSP_fft_zrip(setup, &packed, 1, log2n, FFTDirection(FFT_FORWARD))
        // vDSP doubles what it returns, and keeps the last bin where the first one's empty part is.
        var k: Float = 0.5
        vDSP_vsmul(packed.realp, 1, &k, out.realp, 1, vDSP_Length(half))
        vDSP_vsmul(packed.imagp, 1, &k, out.imagp, 1, vDSP_Length(half))
        out.realp[half] = out.imagp[0]; out.imagp[half] = 0; out.imagp[0] = 0
    }

    func inverse(_ bins: DSPSplitComplex, _ out: UnsafeMutablePointer<Float>) {
        let half = size / 2
        packed.realp.update(from: bins.realp, count: half); packed.imagp.update(from: bins.imagp, count: half)
        packed.imagp[0] = bins.realp[half]
        vDSP_fft_zrip(setup, &packed, 1, log2n, FFTDirection(FFT_INVERSE))
        var k = 1 / Float(size)
        out.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ztoc(&packed, 1, $0, 2, vDSP_Length(half)) }
        vDSP_vsmul(out, 1, &k, out, 1, vDSP_Length(size))
    }
}
