import Foundation
import os
import TonalCore

/// What the speakers are being sent. The output's audio thread writes it, the microphone's reads it, and the main thread
/// changes the ring under both when the route changes.
public final class SpeakerSound: @unchecked Sendable {
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private var ring: TimedRing?
    private var output: UInt32 = 0
    /// The one before stays a while, so the audio thread never frees it.
    private var last: TimedRing?
    /// Somebody listens. The output doesn't write otherwise.
    public var isWanted = false

    public init() {
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
    }
    deinit { lock.deallocate() }

    /// - Parameter output: what it plays on. Another one is another way to the microphone.
    public func follow(_ new: TimedRing?, output: UInt32) {
        os_unfair_lock_lock(lock)
        last = ring
        ring = new
        self.output = output
        os_unfair_lock_unlock(lock)
    }

    func current() -> (ring: TimedRing, output: UInt32)? {
        guard os_unfair_lock_trylock(lock) else { return nil }
        defer { os_unfair_lock_unlock(lock) }
        return ring.map { ($0, output) }
    }
}

/// From the microphone's sound to the voice other apps get: speakers out, noise and room out, equalizer, level.
/// A step that breaks is left out: the voice always goes through, as plain as the microphone gives it if need be.
public final class VoiceChain: @unchecked Sendable {
    public static let rate = 48000.0
    private static let block = EchoCanceller.block
    /// How much earlier the speakers' sound is taken, so an echo never comes before its cause.
    private static let lead = 0.005
    /// Blocks without a miss before the wait gets shorter: about 5 s.
    private static let calm = 940
    private static let rumble = Band(kind: .lowCut, frequency: 80, gain: 0, q: 0.7)

    public let microphone: TimedRing
    private let speakers: SpeakerSound
    private let echo = EchoCanceller()
    private let isolation = VoiceIsolation(sampleRate: VoiceChain.rate, maxFrames: VoiceChain.block)
    public let dsp = DSP(sampleRate: VoiceChain.rate, strips: 1)
    private var removesSpeakers = true, isolates = true
    private var output: UInt32 = 0
    /// How long after it is spoken a sound is read. Grows when the microphone turns out to be slower, and comes back down
    /// after a hiccup, or one bad moment would delay the voice for the rest of the call.
    private(set) var wait: TimeInterval
    /// The shortest wait known to do, and blocks since sound was last missing.
    private var least: TimeInterval, good = 0
    private let voice: UnsafeMutablePointer<Float>, plain: UnsafeMutablePointer<Float>, played: UnsafeMutablePointer<Float>, ready: UnsafeMutablePointer<Float>
    private var count = 0
    /// Blocks a step had to be left out of, since it was last looked at.
    public var faults = 0

    /// - Parameter wait: from a sound being spoken until the microphone has surely delivered it.
    public init(microphoneRate: Double, wait: TimeInterval, speakers: SpeakerSound, settings: MicrophoneSettings) {
        microphone = TimedRing(rate: microphoneRate, outRate: Self.rate)
        self.speakers = speakers
        self.wait = wait + Double(Self.block) / Self.rate + 16 / microphoneRate
        least = self.wait
        func buffer(_ n: Int) -> UnsafeMutablePointer<Float> {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: n)
            p.initialize(repeating: 0, count: n)
            return p
        }
        voice = buffer(Self.block); plain = buffer(Self.block); played = buffer(Self.block); ready = buffer(DSP.maxFrames + Self.block)
        set(settings)
        dsp.prepare()
    }

    deinit { voice.deallocate(); plain.deallocate(); played.deallocate(); ready.deallocate() }

    /// Any thread but the audio thread.
    public func set(_ s: MicrophoneSettings) {
        removesSpeakers = s.removesSpeakers
        isolates = s.isolates
        dsp.set(MasterSettings(bands: s.tone.bands + (s.isolates ? [Self.rumble] : []), preamp: Curve.preamp(s.tone.bands), levels: s.levels))
    }

    /// Fills `out`, one channel, which is heard from `time` on.
    public func render(_ out: UnsafeMutablePointer<Float>, frames: Int, at time: TimeInterval) {
        let frames = min(frames, DSP.maxFrames)
        while count < frames {
            make(at: time + Double(count) / Self.rate - wait)
            if dsp.faulted {
                dsp.requestRestart()
                for i in 0..<Self.block { ready[count + i] = min(max(plain[i], -1), 1) }
            } else {
                for i in 0..<Self.block { ready[count + i] = dsp.output[2 * i] }
            }
            count += Self.block
        }
        out.update(from: ready, count: frames)
        count -= frames
        memmove(ready, ready + frames, count * 4)
    }

    private func make(at time: TimeInterval) {
        microphone.read(voice, frames: Self.block, at: time)
        if microphone.misses > 0 {
            microphone.misses = 0
            wait = min(wait + 0.005, 0.25)
            if good > Self.calm { least = wait }  // missed on the way down, or at the shortest: that was too short
            good = 0
        } else {
            good += 1
            // 20 µs a block, too slow to hear.
            if good > Self.calm, wait > least { wait = max(wait - 0.00002, least) }
        }
        // A broken sample from the device itself.
        if !isWhole(voice) { voice.update(repeating: 0, count: Self.block) }
        plain.update(from: voice, count: Self.block)
        if removesSpeakers, let now = speakers.current() {
            if now.output != output { output = now.output; echo.reset() }
            now.ring.read(played, frames: Self.block, at: time + Self.lead)
            if isWhole(played) { echo.process(voice, speakers: played) }
            if !isWhole(voice) { echo.reset(); voice.update(from: plain, count: Self.block); faults += 1 }
        }
        if isolates {
            isolation?.process(voice, frames: Self.block)
            if !isWhole(voice) { voice.update(from: plain, count: Self.block); faults += 1 }
        }
        dsp.begin(frames: Self.block)
        dsp.add(strip: 0, voice, channels: 1, frames: Self.block)
        dsp.finish(frames: Self.block)
    }

    private func isWhole(_ x: UnsafePointer<Float>) -> Bool {
        var sum: Float = 0
        for i in 0..<Self.block { sum += x[i] * 0 }
        return sum == 0
    }
}
