import Accelerate

/// Takes the speakers' sound out of the microphone's, given what the speakers were sent.
///
/// A filter learns the way from the speakers to the microphone, room included, and its guess of the echo is subtracted: a
/// partitioned frequency-domain Kalman filter (Kuech, Mabande, Enzner 2014), which goes on learning while both sides talk.
/// What such a filter can't guess, like a speaker's distortion, `EchoSuppressor` turns down after it.
public final class EchoCanceller {
    public static let block = 256
    /// Longest echo it can learn, delay included: 341 ms at 48 kHz.
    private static let partitions = 64
    /// How fast a learnt path is doubted.
    private static let memory: Float = 0.9995

    private let fft = RealFFT(size: 2 * EchoCanceller.block)
    private let bins = EchoCanceller.block + 1
    // One stretch of `bins` for each partition.
    private let far: DSPSplitComplex, path: DSPSplitComplex
    private let farPower: UnsafeMutablePointer<Float>, doubt: UnsafeMutablePointer<Float>
    private var newest = 0
    private let guess: DSPSplitComplex, error: DSPSplitComplex, change: DSPSplitComplex
    private var zero = RealFFT.split(EchoCanceller.block + 1)
    private let noise: UnsafeMutablePointer<Float>, total: UnsafeMutablePointer<Float>, a: UnsafeMutablePointer<Float>, b: UnsafeMutablePointer<Float>
    private let farTime: UnsafeMutablePointer<Float>, time: UnsafeMutablePointer<Float>, echo: UnsafeMutablePointer<Float>
    private let suppressor = EchoSuppressor()

    public init() {
        let n = Self.partitions * (Self.block + 1)
        func buffer(_ count: Int, _ value: Float = 0) -> UnsafeMutablePointer<Float> {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: count)
            p.initialize(repeating: value, count: count)
            return p
        }
        far = RealFFT.split(n); path = RealFFT.split(n)
        farPower = buffer(n); doubt = buffer(n, 1)
        guess = RealFFT.split(Self.block + 1); error = RealFFT.split(Self.block + 1); change = RealFFT.split(Self.block + 1)
        noise = buffer(Self.block + 1); total = buffer(Self.block + 1); a = buffer(Self.block + 1); b = buffer(Self.block + 1)
        farTime = buffer(2 * Self.block); time = buffer(2 * Self.block); echo = buffer(Self.block)
    }

    deinit {
        [far, path, guess, error, change, zero].forEach(RealFFT.free)
        [farPower, doubt, noise, total, a, b, farTime, time, echo].forEach { $0.deallocate() }
    }

    private func part(_ s: DSPSplitComplex, _ i: Int) -> DSPSplitComplex { DSPSplitComplex(realp: s.realp + i * bins, imagp: s.imagp + i * bins) }

    /// Forgets the room.
    public func reset() {
        let n = Self.partitions * bins
        for s in [far, path] { s.realp.update(repeating: 0, count: n); s.imagp.update(repeating: 0, count: n) }
        farPower.update(repeating: 0, count: n); doubt.update(repeating: 1, count: n)
        noise.update(repeating: 0, count: bins); farTime.update(repeating: 0, count: 2 * Self.block)
        suppressor.reset()
    }

    /// One block: `mic` in place, and what the speakers played from the same moment on. Delays by one block.
    public func process(_ mic: UnsafeMutablePointer<Float>, speakers: UnsafePointer<Float>) {
        let block = Self.block, count = vDSP_Length(bins), partitions = Self.partitions
        farTime.update(from: farTime + block, count: block)
        (farTime + block).update(from: speakers, count: block)
        newest = (newest + partitions - 1) % partitions
        var x = part(far, newest)
        fft.forward(farTime, x)
        vDSP_zvmags(&x, 1, farPower + newest * bins, 1, count)

        // The echo as the filter expects it.
        var sum = guess
        vDSP_vclr(sum.realp, 1, count); vDSP_vclr(sum.imagp, 1, count)
        for p in 0..<partitions {
            var x = part(far, (newest + p) % partitions), h = part(path, p)
            vDSP_zvma(&x, 1, &h, 1, &sum, 1, &sum, 1, count)
        }
        fft.inverse(guess, time)
        echo.update(from: time + block, count: block)
        vDSP_vsub(echo, 1, mic, 1, mic, 1, vDSP_Length(block))

        // What is left teaches the filter, the less the more of it is somebody talking.
        vDSP_vclr(time, 1, vDSP_Length(block))
        (time + block).update(from: mic, count: block)
        fft.forward(time, error)
        var e = error
        vDSP_zvmags(&e, 1, a, 1, count)
        var half: Float = 0.5
        vDSP_vintb(noise, 1, a, 1, &half, noise, 1, count)
        var tiny: Float = 1e-6
        vDSP_vsadd(noise, 1, &tiny, total, 1, count)
        for p in 0..<partitions {
            vDSP_vmul(doubt + p * bins, 1, farPower + ((newest + p) % partitions) * bins, 1, a, 1, count)
            vDSP_vsma(a, 1, &half, total, 1, total, 1, count)
        }
        var keep = Self.memory * Self.memory, renew = 1 - keep, minusHalf: Float = -0.5, one: Float = 1
        for p in 0..<partitions {
            let slot = (newest + p) % partitions
            var x = part(far, slot), h = part(path, p), d = change
            let doubt = doubt + p * bins
            vDSP_vdiv(total, 1, doubt, 1, a, 1, count)              // a: gain
            vDSP_zvcma(&x, 1, &e, 1, &zero, 1, &d, 1, count)
            vDSP_zrvmul(&d, 1, a, 1, &d, 1, count)
            vDSP_vmul(a, 1, farPower + slot * bins, 1, a, 1, count)
            vDSP_vsmsa(a, 1, &minusHalf, &one, a, 1, count)
            vDSP_vmul(doubt, 1, a, 1, doubt, 1, count)
            vDSP_zvmags(&h, 1, b, 1, count)
            vDSP_vsmsma(doubt, 1, &keep, b, 1, &renew, doubt, 1, count)
            // Only as long as its partition.
            fft.inverse(change, time)
            vDSP_vclr(time + block, 1, vDSP_Length(block))
            fft.forward(time, change)
            vDSP_zvadd(&h, 1, &d, 1, &h, 1, count)
        }
        suppressor.process(mic, echo: echo)
    }
}

/// Turns down, pitch by pitch, what the filter left of the echo.
final class EchoSuppressor {
    private static let block = EchoCanceller.block, bins = block + 1
    /// 36 dB down at most.
    private static let floor: Float = 0.016

    private let fft = RealFFT(size: 2 * block)
    private let window: UnsafeMutablePointer<Float>, voiceTime: UnsafeMutablePointer<Float>, echoTime: UnsafeMutablePointer<Float>
    private let work: UnsafeMutablePointer<Float>, tail: UnsafeMutablePointer<Float>
    private let voice = RealFFT.split(bins), echo = RealFFT.split(bins)
    private let voicePower: UnsafeMutablePointer<Float>, echoPower: UnsafeMutablePointer<Float>, leak: UnsafeMutablePointer<Float>
    private let left: UnsafeMutablePointer<Float>, gain: UnsafeMutablePointer<Float>, wanted: UnsafeMutablePointer<Float>

    init() {
        func buffer(_ count: Int) -> UnsafeMutablePointer<Float> {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: count)
            p.initialize(repeating: 0, count: count)
            return p
        }
        let n = 2 * Self.block
        window = buffer(n); voiceTime = buffer(n); echoTime = buffer(n); work = buffer(n); tail = buffer(Self.block)
        for i in 0..<n { window[i] = sin(.pi * (Float(i) + 0.5) / Float(n)) }
        voicePower = buffer(Self.bins); echoPower = buffer(Self.bins); leak = buffer(Self.bins)
        left = buffer(Self.bins); gain = buffer(Self.bins); wanted = buffer(Self.bins)
        reset()
    }

    deinit {
        [window, voiceTime, echoTime, work, tail, voicePower, echoPower, leak, left, gain, wanted].forEach { $0.deallocate() }
        RealFFT.free(voice); RealFFT.free(echo)
    }

    func reset() {
        for p in [voiceTime, echoTime] { p.update(repeating: 0, count: 2 * Self.block) }
        tail.update(repeating: 0, count: Self.block)
        for p in [voicePower, echoPower, left] { p.update(repeating: 0, count: Self.bins) }
        // Nothing is known of the filter yet: all of the echo may be left.
        leak.update(repeating: 1, count: Self.bins); gain.update(repeating: 1, count: Self.bins)
    }

    func process(_ x: UnsafeMutablePointer<Float>, echo guess: UnsafePointer<Float>) {
        let block = Self.block, bins = Self.bins
        for (time, new, out) in [(voiceTime, UnsafePointer(x), voice), (echoTime, guess, echo)] {
            time.update(from: time + block, count: block)
            (time + block).update(from: new, count: block)
            vDSP_vmul(time, 1, window, 1, work, 1, vDSP_Length(2 * block))
            fft.forward(work, out)
        }
        for k in 0..<bins {
            let v = voice.realp[k] * voice.realp[k] + voice.imagp[k] * voice.imagp[k]
            let e = echo.realp[k] * echo.realp[k] + echo.imagp[k] * echo.imagp[k]
            voicePower[k] += (v - voicePower[k]) * 0.4
            echoPower[k] += (e - echoPower[k]) * 0.4
            // The least that comes through while the speakers play is what the filter misses; anything more is a voice.
            if echoPower[k] > 1e-5 {
                let share = voicePower[k] / echoPower[k]
                leak[k] = share < leak[k] ? leak[k] + (share - leak[k]) * 0.1 : min(leak[k] * 1.004, 1)
            }
            left[k] = max(leak[k] * echoPower[k] * 4, left[k] * 0.8)
            wanted[k] = max(1 - 1.5 * left[k] / (voicePower[k] + 1e-9), Self.floor)
        }
        for k in 0..<bins {
            let near = (wanted[max(k - 1, 0)] + 2 * wanted[k] + wanted[min(k + 1, bins - 1)]) / 4
            gain[k] += (near - gain[k]) * (near < gain[k] ? 0.7 : 0.4)
            voice.realp[k] *= gain[k]; voice.imagp[k] *= gain[k]
        }
        fft.inverse(voice, work)
        vDSP_vmul(work, 1, window, 1, work, 1, vDSP_Length(2 * block))
        vDSP_vadd(work, 1, tail, 1, x, 1, vDSP_Length(block))
        tail.update(from: work + block, count: block)
    }
}
