import CoreAudio
import Foundation
import MicCore
import TonalCore

/// One listen: the real microphone in, `VoiceChain`, the hidden side of Otho Microphone out. Made for each time an app
/// starts to listen, so the real microphone is on for no longer than that. It listens once made, and is heard after `play`.
final class MicEngine: @unchecked Sendable {
    let chain: VoiceChain
    let source: AudioObjectID
    let rate: Double
    private let feed: AudioObjectID
    private let speakers: SpeakerSound
    private var input: AudioDeviceIOProcID?, output: AudioDeviceIOProcID?
    private let counter = Counter()

    /// Written by the audio threads, read by the main one.
    private final class Counter: @unchecked Sendable { var heard = 0, played = 0 }
    /// Buffers from the microphone and buffers played, so far.
    var buffers: (heard: Int, played: Int) { (counter.heard, counter.played) }

    /// Blocks on coreaudiod, for seconds with some microphones. Nil when a device doesn't start.
    init?(source: AudioObjectID, feed: AudioObjectID, speakers: SpeakerSound, settings: MicrophoneSettings) {
        self.source = source
        self.feed = feed
        self.speakers = speakers
        rate = CA.get(source, kAudioDevicePropertyNominalSampleRate, default: Float64(0))
        guard rate > 0 else { return nil }
        CA.set(source, kAudioDevicePropertyBufferFrameSize, UInt32(rate * 0.0054))
        CA.set(feed, kAudioDevicePropertyBufferFrameSize, UInt32(256))
        let frames = CA.get(source, kAudioDevicePropertyBufferFrameSize, default: UInt32(512))
        let safety = CA.get(source, kAudioDevicePropertySafetyOffset, scope: kAudioObjectPropertyScopeInput, default: UInt32(0))
        let feedFrames = CA.get(feed, kAudioDevicePropertyBufferFrameSize, default: UInt32(512))
        chain = VoiceChain(microphoneRate: rate, wait: Double(frames + safety) / rate + 2 * Double(feedFrames) / VoiceChain.rate + 0.003, speakers: speakers, settings: settings)

        let chain = chain, counter = counter, tick = CA.secondsPerTick
        // No queue: the blocks run on Core Audio's own real-time threads.
        let made = AudioDeviceCreateIOProcIDWithBlock(&input, source, nil) { _, data, time, _, _ in
            let buffer = data.pointee.mBuffers, channels = Int(max(buffer.mNumberChannels, 1))
            guard let x = buffer.mData?.assumingMemoryBound(to: Float.self) else { return }
            counter.heard += 1
            chain.microphone.write(x, channels: channels, frames: Int(buffer.mDataByteSize) / (4 * channels), at: Double(time.pointee.mHostTime) * tick)
        }
        let played = AudioDeviceCreateIOProcIDWithBlock(&output, feed, nil) { _, _, _, data, time in
            let buffer = data.pointee.mBuffers
            guard let x = buffer.mData?.assumingMemoryBound(to: Float.self) else { return }
            counter.played += 1
            chain.render(x, frames: Int(buffer.mDataByteSize) / 4, at: Double(time.pointee.mHostTime) * tick)
        }
        guard made == noErr, played == noErr, AudioDeviceStart(source, input) == noErr else { stop(); return nil }
    }

    /// False when the driver doesn't take it.
    func play() -> Bool {
        guard AudioDeviceStart(feed, output) == noErr else { stop(); return false }
        speakers.isWanted = true
        return true
    }

    func stop() {
        for (device, proc) in [(feed, output), (source, input)] {
            guard let proc else { continue }
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
        input = nil; output = nil
    }
}
