import AppKit
import CoreAudio
import Foundation

/// Routes all system audio through Tonal using Core Audio process taps (macOS 14.4+, no driver).
///
/// Graph: one global tap (every process except Tonal and the apps with their own volume) plus one tap per
/// customised app, all muted at the source, gathered in a private aggregate device whose IOProc mixes them
/// with per-app gain, runs the EQ, and writes to the real output device.
/// Mutated only on Store.engineQueue while a rebuild is in flight; the main thread reads it only between rebuilds.
final class AudioEngine: @unchecked Sendable {
    let dsp = DSP()
    private(set) var sampleRate: Double = 48000
    private(set) var lastError: String? {
        didSet { if let lastError, lastError != oldValue { Log.error("engine: \(lastError)") } }
    }

    private var taps: [AudioObjectID] = []
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var tappedGroups: [String: Set<AudioObjectID>] = [:]
    private let ioQueue = DispatchQueue(label: "tonal.io", qos: .userInteractive)

    var onRebuild: (() -> Void)?

    /// - Parameter groups: app key → its process objects, for apps whose volume isn't 100%.
    /// - Parameter gains: app key → linear gain.
    func start(groups: [String: [AudioObjectID]], gains: [String: Float]) {
        stop()
        let output = CA.defaultOutputDevice
        guard output != kAudioObjectUnknown, let outputUID = CA.getString(output, kAudioDevicePropertyDeviceUID) else {
            lastError = "No output device"
            return
        }
        let me = CA.processObject(for: getpid())
        let ordered = groups.keys.sorted().filter { !(groups[$0] ?? []).isEmpty }.prefix(DSP.maxTaps - 1)
        var excluded = ordered.flatMap { groups[$0] ?? [] }
        if let me { excluded.append(me) }
        // Tonal processes what plays on the default output only. A process playing to another device is left alone:
        // that includes eqMac/Loopback-style apps replaying our own output to the real device, which would feed back.
        elsewhere = Self.processesPlayingElsewhere(than: output)
        excluded += elsewhere

        var tapUUIDs: [String] = []
        func makeTap(_ desc: CATapDescription) -> Bool {
            desc.uuid = UUID()
            desc.muteBehavior = .mutedWhenTapped
            desc.isPrivate = true
            desc.name = "Tonal"
            var tap = AudioObjectID(kAudioObjectUnknown)
            let status = AudioHardwareCreateProcessTap(desc, &tap)
            guard status == noErr else {
                lastError = "Audio capture is off. Allow Tonal in System Settings › Privacy & Security › Screen & System Audio Recording. (\(status))"
                return false
            }
            taps.append(tap)
            tapUUIDs.append(desc.uuid.uuidString)
            return true
        }

        guard makeTap(CATapDescription(stereoGlobalTapButExcludeProcesses: excluded)) else { stop(); return }
        dsp.gains[0] = 1
        for (i, key) in ordered.enumerated() {
            guard makeTap(CATapDescription(stereoMixdownOfProcesses: groups[key] ?? [])) else { stop(); return }
            dsp.gains[i + 1] = gains[key] ?? 1
        }
        tappedGroups = Dictionary(uniqueKeysWithValues: ordered.map { ($0, Set(groups[$0] ?? [])) })
        tapKeys = Array(ordered)

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Tonal",
            kAudioAggregateDeviceUIDKey: "tonal.aggregate.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: tapUUIDs.map {
                [kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: $0] as [String: Any]
            },
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(description as CFDictionary, &agg) == noErr else {
            lastError = "Could not create the output route"
            stop(); return
        }
        aggregate = agg
        sampleRate = CA.get(agg, kAudioDevicePropertyNominalSampleRate, default: Float64(48000))
        dsp.tapCount = tapUUIDs.count
        dsp.setSampleRate(sampleRate)
        dsp.resetForStart()

        let dsp = self.dsp
        let tapCount = tapUUIDs.count
        var proc: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, agg, ioQueue) { _, input, _, output, _ in
            Self.render(dsp: dsp, tapCount: tapCount, input: input, output: output)
        }
        guard status == noErr, let proc else { lastError = "Could not open the output route"; stop(); return }
        procID = proc
        guard AudioDeviceStart(agg, proc) == noErr else { lastError = "Could not start audio"; stop(); return }
        lastError = nil
        let outName = CA.getString(output, kAudioObjectPropertyName) ?? outputUID
        Log.info("engine started: output='\(outName)' sampleRate=\(sampleRate) taps=\(tapUUIDs.count) " +
                 "ownTaps=\(Array(ordered)) gains=\(ordered.map { gains[$0] ?? 1 }) excludedProcs=\(excluded.count)")
        CA.listen(agg, kAudioDeviceProcessorOverload) { Log.warn("engine: IO overload on aggregate (audio thread missed a deadline)") }
        onRebuild?()
    }

    private(set) var tapKeys: [String] = []

    var isRunning: Bool { procID != nil }

    /// Processes whose output goes to some device other than `output`.
    private static func processesPlayingElsewhere(than output: AudioObjectID) -> Set<AudioObjectID> {
        Set(CA.getArray(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList).filter {
            let devices = CA.getArray($0, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
            return !devices.isEmpty && !devices.contains(output)
        })
    }
    private var elsewhere: Set<AudioObjectID> = []

    /// True only when what we hear would be wrong: the output moved, the set of customised apps changed, a
    /// customised app's process is playing outside its tap, or a process moved to or from another output device.
    /// Helpers that spawn or exit without playing don't count; every rebuild is a short gap in the audio.
    func rebuildReason(groups: [String: [AudioObjectID]]) -> String? {
        let output = CA.defaultOutputDevice
        if output != currentOutput { return "output device changed" }
        // The device switched rate (e.g. another app set 44.1 kHz): filters and ramps must be recomputed.
        let rate = CA.get(aggregate, kAudioDevicePropertyNominalSampleRate, default: Float64(0))
        if rate != sampleRate { return "sample rate \(sampleRate) → \(rate)" }
        let wanted = groups.filter { !$0.value.isEmpty }
        // Only an app that gained a tap matters; a customised app that quit leaves a harmless, empty tap behind.
        let added = Set(wanted.keys).subtracting(tappedGroups.keys)
        if !added.isEmpty { return "customised apps added \(added.sorted())" }
        for (key, procs) in wanted {
            let tapped = tappedGroups[key] ?? []
            if procs.contains(where: { !tapped.contains($0) && CA.get($0, kAudioProcessPropertyIsRunningOutput, default: UInt32(0)) != 0 }) {
                return "'\(key)' plays outside its tap"
            }
        }
        let now = Self.processesPlayingElsewhere(than: output)
        return now != elsewhere ? "processes on other devices \(elsewhere.count) → \(now.count)" : nil
    }

    private var currentOutput: AudioObjectID {
        CA.getArray(aggregate, kAudioAggregateDevicePropertyActiveSubDeviceList).first ?? CA.defaultOutputDevice
    }

    func setGain(_ gain: Float, for key: String) {
        guard let i = tapKeys.firstIndex(of: key) else { return }
        dsp.gains[i + 1] = gain
    }

    func stop() {
        if procID != nil || !taps.isEmpty { Log.info("engine stopping: fading out (level=\(dsp.level))") }
        // Ramp our output to silence before the taps go away; then apps return to the device directly.
        if procID != nil {
            dsp.fadeTarget = 0
            let deadline = Date().addingTimeInterval(0.25)
            while dsp.level > 0.001, Date() < deadline { usleep(5000) }
        }
        if let procID, aggregate != kAudioObjectUnknown {
            AudioDeviceStop(aggregate, procID)
            AudioDeviceDestroyIOProcID(aggregate, procID)
        }
        procID = nil
        if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate) }
        aggregate = AudioObjectID(kAudioObjectUnknown)
        taps.forEach { AudioHardwareDestroyProcessTap($0) }
        taps = []
        tappedGroups = [:]
        tapKeys = []
        dsp.tapCount = 0
    }

    private static func render(dsp: DSP, tapCount: Int,
                               input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>) {
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outs = UnsafeMutableAudioBufferListPointer(output)
        guard outs.count > 0 else { return }
        let outChannels = Int(max(outs[0].mNumberChannels, 1))
        let frames = min(Int(outs[0].mDataByteSize) / (4 * outChannels), 16384)
        dsp.callbacks += 1
        let s = dsp.scratch
        s.update(repeating: 0, count: frames * 2)

        // Taps are the last `tapCount` input buffers; the output device's own inputs (if any) come first.
        let offset = max(ins.count - tapCount, 0)
        for t in 0..<min(tapCount, ins.count) {
            let buf = ins[offset + t]
            guard let data = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let ch = Int(max(buf.mNumberChannels, 1))
            let n = min(frames, Int(buf.mDataByteSize) / (4 * ch))
            if n < frames { dsp.shortBuffers += 1 }
            let right = ch > 1 ? 1 : 0
            for i in 0..<n {
                let g = dsp.stepGain(t)
                s[2 * i] += data[i * ch] * g
                s[2 * i + 1] += data[i * ch + right] * g
            }
        }

        dsp.process(frames: frames)

        if outs.count == 1 {
            guard let out = outs[0].mData?.assumingMemoryBound(to: Float.self) else { return }
            for i in 0..<frames {
                for c in 0..<outChannels {
                    out[i * outChannels + c] = c < 2 ? s[2 * i + c] : 0
                }
            }
        } else {
            for (c, buf) in outs.enumerated() {
                guard let out = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let n = min(frames, Int(buf.mDataByteSize) / 4)
                for i in 0..<n { out[i] = c < 2 ? s[2 * i + c] : 0 }
            }
        }
    }
}
