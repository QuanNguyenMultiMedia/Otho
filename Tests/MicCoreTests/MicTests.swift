import TonalCore
import XCTest
@testable import MicCore

final class MicTests: XCTestCase {
    func db(_ x: ArraySlice<Float>) -> Double { 10 * log10(max(x.reduce(0.0) { $0 + Double($1 * $1) } / Double(max(x.count, 1)), 1e-15)) }

    /// Noise that comes and goes like syllables, the same every time.
    func speech(_ seconds: Double, seed: UInt64) -> [Float] {
        var s = seed, low: Float = 0
        return (0..<Int(seconds * 48000)).map { i in
            s = s &* 6364136223846793005 &+ 1442695040888963407
            low += (Float(Int32(truncatingIfNeeded: s >> 32)) / Float(Int32.max) - low) * 0.3
            return low * Float(max(sin(Double(i) / 48000 * 2 * .pi * 3 + Double(seed)), 0)) * 0.8
        }
    }

    /// A few reflections after `delay` samples.
    func room(_ x: [Float], delay: Int) -> [Float] {
        x.indices.map { i in [(0, Float(0.5)), (311, -0.2), (1207, 0.12), (4003, 0.05)].reduce(0) { i >= delay + $1.0 ? $0 + x[i - delay - $1.0] * $1.1 : $0 } }
    }

    /// Two clocks, two rates, uneven buffers and trembling times: what is read is what was written.
    func testRingLinesUpDifferentClocks() {
        for rate in [44100.0, 48000, 24000, 96000] {
            let real = rate * 1.0001, ring = TimedRing(rate: rate, outRate: 48000)
            var written = 0, worst: Float = 0, out = [Float](repeating: 0, count: 256)
            func tone(_ t: Double) -> Float { Float(sin(2 * .pi * 1000 * t)) }
            for b in 0..<1500 {
                let now = 100 + Double(b) * 256 / 48000
                while Double(written) / real + 100 < now + 0.03 {
                    let x = (0..<480).map { tone(100 + Double(written + $0) / real) }
                    ring.write(x, channels: 1, frames: 480, at: 100 + Double(written) / real + Double(b % 3 - 1) * 5e-6)
                    written += 480
                }
                ring.read(&out, frames: 256, at: now)
                if b > 800 { for i in 0..<256 { worst = max(worst, abs(out[i] - tone(now + Double(i) / 48000))) } }
            }
            XCTAssertLessThan(worst, 0.05, "at \(rate)")
            XCTAssertEqual(ring.misses, 0)
        }
    }

    func testRingIsSilentWhereNothingWasWritten() {
        let ring = TimedRing(rate: 48000, outRate: 48000)
        var out = [Float](repeating: 1, count: 256)
        ring.read(&out, frames: 256, at: 5)
        XCTAssertEqual(out.max(), 0)
        ring.write([Float](repeating: 1, count: 4800), channels: 1, frames: 4800, at: 5)
        ring.read(&out, frames: 256, at: 6)
        XCTAssertEqual(out.max(), 0)
        XCTAssertEqual(ring.misses, 1)
    }

    func testSpeakersGoAndTheVoiceStays() {
        let far = speech(6, seed: 7), near = [Float](repeating: 0, count: 4 * 48000) + speech(2, seed: 3).map { $0 * 0.6 }
        let heard = room(far, delay: 1500)
        var x = zip(heard, near).map { $0 + $1 }
        let canceller = EchoCanceller()
        x.withUnsafeMutableBufferPointer { x in
            far.withUnsafeBufferPointer { far in
                for b in stride(from: 0, to: 6 * 48000 - 255, by: 256) { canceller.process(x.baseAddress! + b, speakers: far.baseAddress! + b) }
            }
        }
        XCTAssertLessThan(db(x[96000..<180000]), db(heard[96000..<180000]) - 30)
        // Both at once: what comes out is the voice, one block later, at nearly its own level.
        let both = 200_000..<287_000
        var same = 0.0, power = 0.0
        for i in both { same += Double(near[i] * x[i + 256]); power += Double(near[i] * near[i]) }
        XCTAssertEqual(20 * log10(same / power), 0, accuracy: 2.5)
    }

    func testAVoiceAloneIsLeftAlone() {
        let near = speech(2, seed: 3), silence = [Float](repeating: 0, count: 256)
        var x = near
        let canceller = EchoCanceller()
        x.withUnsafeMutableBufferPointer { x in
            for b in stride(from: 0, to: 2 * 48000 - 255, by: 256) { canceller.process(x.baseAddress! + b, speakers: silence) }
        }
        for i in stride(from: 1000, to: 90000, by: 7) { XCTAssertEqual(x[i + 256], near[i], accuracy: 0.001) }
    }

    /// The whole way, with every device on its own clock and in its own buffers.
    func testChainTakesTheSpeakersOut() {
        let far = speech(8, seed: 7), heard = room(far, delay: 900)
        func render(_ removes: Bool) -> [Float] {
            var s = MicrophoneSettings()
            s.isolates = false; s.levels = false; s.removesSpeakers = removes
            let speakers = SpeakerSound(), ring = TimedRing(rate: 48000, outRate: 48000)
            speakers.follow(ring, output: 1)
            let chain = VoiceChain(microphoneRate: 48000, wait: 0.03, speakers: speakers, settings: s)
            var out = [Float](), block = [Float](repeating: 0, count: 480), mic = 0, played = 0
            for b in 0..<750 {
                let now = Double(b) * 0.01
                // Played ahead of time, heard after it.
                while Double(played) / 48000 < now + 0.02, played + 512 < far.count {
                    far.withUnsafeBufferPointer { ring.write($0.baseAddress! + played, channels: 1, frames: 512, at: 10 + Double(played) / 48000) }
                    played += 512
                }
                while Double(mic + 512) / 48000 < now {
                    heard.withUnsafeBufferPointer { chain.microphone.write($0.baseAddress! + mic, channels: 1, frames: 512, at: 10 + Double(mic) / 48000) }
                    mic += 512
                }
                chain.render(&block, frames: 480, at: 10 + now + 0.01)
                out += block
            }
            return out
        }
        let with = render(true), without = render(false)
        XCTAssertGreaterThan(db(without[200_000..<340_000]), -40)
        XCTAssertLessThan(db(with[200_000..<340_000]), db(without[200_000..<340_000]) - 25)
    }

    /// Steady noise goes; needs Apple's unit, which every Mac Otho runs on has.
    func testIsolationTakesNoiseOut() throws {
        let isolation = try XCTUnwrap(VoiceIsolation(sampleRate: 48000, maxFrames: 256))
        let noise = speech(3, seed: 9).enumerated().map { i, _ in Float.random(in: -0.05...0.05) }
        var x = noise
        x.withUnsafeMutableBufferPointer { x in for b in stride(from: 0, to: 3 * 48000 - 255, by: 256) { isolation.process(x.baseAddress! + b, frames: 256) } }
        XCTAssertLessThan(db(x[72000..<140_000]), db(noise[72000..<140_000]) - 20)
    }

    /// A hiccup makes the voice late for a while, not for the rest of the call. A slower microphone settles without gaps.
    func testTheWaitComesBackDown() {
        func run(late: @escaping (Int) -> Bool, blocks: Int) -> (waits: [Double], gaps: Int) {
            var s = MicrophoneSettings()
            s.isolates = false; s.levels = false; s.removesSpeakers = false
            let chain = VoiceChain(microphoneRate: 48000, wait: 0.02, speakers: SpeakerSound(), settings: s)
            let x = [Float](repeating: 0.1, count: 480)
            var out = [Float](repeating: 0, count: 480), waits = [Double](), sent = 0, last = 0.0, gaps = 0
            for b in 0..<blocks {
                while sent <= (late(b) ? b - 5 : b) { chain.microphone.write(x, channels: 1, frames: 480, at: 10 + Double(sent) * 0.01); sent += 1 }
                chain.render(&out, frames: 480, at: 10 + Double(b) * 0.01 + 0.01)
                if b > blocks / 2, chain.wait > last + 0.004 { gaps += 1 }
                last = chain.wait
                waits.append(last)
            }
            return (waits, gaps)
        }
        let hiccup = run(late: { (100..<105).contains($0) }, blocks: 6000)
        XCTAssertGreaterThan(hiccup.waits[200], hiccup.waits[50] + 0.01)
        XCTAssertEqual(hiccup.waits.last!, hiccup.waits[50], accuracy: 0.0001)
        XCTAssertLessThanOrEqual(run(late: { _ in true }, blocks: 12000).gaps, 1)
    }

    /// Broken samples, from the device or from a filter, cost a moment at most.
    func testTheVoiceGoesThroughAFault() {
        var s = MicrophoneSettings()
        s.isolates = false; s.levels = false
        let speakers = SpeakerSound(), played = TimedRing(rate: 48000, outRate: 48000)
        speakers.follow(played, output: 1)
        let chain = VoiceChain(microphoneRate: 48000, wait: 0.03, speakers: speakers, settings: s)
        let near = speech(4, seed: 3)
        var out = [Float](), block = [Float](repeating: 0, count: 480)
        for b in 0..<390 {
            var x = Array(near[b * 480..<(b + 1) * 480]), far = [Float](repeating: 0.01, count: 480)
            if b == 100 { x[7] = .nan }
            if b == 150 { far[9] = .infinity }
            chain.microphone.write(x, channels: 1, frames: 480, at: 10 + Double(b) * 0.01)
            played.write(far, channels: 1, frames: 480, at: 10 + Double(b) * 0.01)
            chain.render(&block, frames: 480, at: 10 + Double(b) * 0.01 + 0.01)
            out += block
        }
        XCTAssertTrue(out.allSatisfy(\.isFinite))
        XCTAssertEqual(db(out[90_000..<180_000]), db(near[90_000..<180_000]), accuracy: 1.5)
    }
}
