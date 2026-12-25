import AppKit
import CoreAudio
import Foundation
import MicCore
import TonalCore

/// What a route should play: the output, the apps that need a tap of their own, and the output stage.
struct RouteConfig {
    struct App {
        let key: String
        let processes: [AudioObjectID]
        /// Bundle IDs that are this app's alone, so its next process is in the tap from its first sample (macOS 26).
        let bundleIDs: [String]
        let settings: StripSettings
    }
    let output: AudioObjectID
    let apps: [App]
    let master: MasterSettings
    /// How loud this plays next to the untouched sound.
    let loudness: Double
    /// The running route may be dead, as after sleep: never keep it when the new one fails.
    let replacesDead: Bool
    /// Start with the first sound rather than now.
    let waits: Bool
}

/// Routes all system audio through Tonal using Core Audio process taps (macOS 14.4+, no driver).
///
/// Graph: one global tap (every process except Tonal and the apps with their own tap) plus one tap per app that
/// has its own settings, is being levelled or is in a call. All are muted at the source and gathered in a private
/// aggregate device whose IOProc renders them through `DSP` to the real output device.
/// Mutated only on Store.engineQueue while a rebuild is in flight; the main thread reads it only between rebuilds.
final class AudioEngine: @unchecked Sendable {
    private static let maxAppTaps = 63

    /// One live graph: taps, aggregate, IOProc and the DSP that renders it. Each rebuild makes a new one.
    private final class Route {
        var dsp: DSP?
        var taps: [AudioObjectID] = []
        var aggregate = AudioObjectID(kAudioObjectUnknown)
        var procID: AudioDeviceIOProcID?
        var waits = false

        /// Ramps to silence (≤ 250 ms), then destroys the IOProc, aggregate and taps. Tapped apps unmute after this,
        /// so it only runs once another route has taken over or Tonal is meant to step aside.
        func teardown() {
            if procID != nil, let dsp {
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
        }
    }

    /// The live route's DSP (the last one when no route is up). Swapped on the engine queue at the end of a rebuild.
    private(set) var dsp = DSP(sampleRate: 48000, strips: 1)
    private var route: Route?
    var sampleRate: Double { dsp.sampleRate }
    private(set) var lastError: Problem? {
        didSet { if let lastError, lastError != oldValue { Log.error("engine: \(lastError.text)") } }
    }

    /// What the output plays, for Otho Microphone to take out of the voice.
    let speakers = SpeakerSound()

    private var tappedGroups: [String: Set<AudioObjectID>] = [:]
    /// The last start failed, but the route before it plays on.
    private(set) var keptOldRoute = false

    var onRebuild: (() -> Void)?

    /// Make-before-break: the new route starts while the old one still holds its taps, and the old one fades out only
    /// once the new one renders. Tearing down first lets every app play straight to the device, unfiltered, for the
    /// ~300 ms coreaudiod takes to build a route.
    func start(_ config: RouteConfig) {
        let old = route
        let output = config.output
        keptOldRoute = false
        // From here a crash would leave every app at full level.
        Watchdog.guardOutput(true)
        func fail(_ message: Problem, _ new: Route) {
            new.teardown()
            if old != nil, output == currentOutput, !config.replacesDead {
                Log.warn("engine: new route failed (\(message.text)); the old one plays on")
                keptOldRoute = true
                return
            }
            lastError = message
            stepAside(loudness: config.loudness)
        }
        guard output != kAudioObjectUnknown, let outputUID = CA.getString(output, kAudioDevicePropertyDeviceUID) else {
            lastError = "No output device"
            stop()
            return
        }
        // Without it the tap would hear Otho's own output, and the sound would howl.
        guard let me = CA.processObject(for: getpid()) else { fail("Could not start audio", Route()); return }
        // An app that isn't running can only be tapped by bundle ID. Running ones come first when there are too many.
        let apps = Array((config.apps.filter { !$0.processes.isEmpty } + config.apps.filter { $0.processes.isEmpty && Self.tapsByBundleID && !$0.bundleIDs.isEmpty })
            .prefix(Self.maxAppTaps))
        var excluded = apps.flatMap(\.processes) + [me]
        // Tonal processes what plays on the default output only. A process playing to another device is left alone:
        // that includes eqMac/Loopback-style apps replaying our own output to the real device, which would feed back.
        let elsewhereNow = Self.processesPlayingElsewhere(than: output)
        excluded += elsewhereNow

        let new = Route()
        new.waits = config.waits
        var tapUUIDs: [String] = []
        func makeTap(_ desc: CATapDescription, bundleIDs: [String]) -> Bool {
            if #available(macOS 26.0, *) { desc.bundleIDs = bundleIDs }
            desc.uuid = UUID()
            desc.muteBehavior = .mutedWhenTapped
            desc.isPrivate = true
            desc.name = "Otho"
            var tap = AudioObjectID(kAudioObjectUnknown)
            let status = AudioHardwareCreateProcessTap(desc, &tap)
            guard status == noErr else {
                fail(CapturePermission.status == .granted ? "Could not capture the sound of your apps (\(status))."
                     : Problem("Audio capture is off. Allow Otho under Screen & System Audio Recording. (\(status))", page: .systemAudio), new)
                return false
            }
            new.taps.append(tap)
            tapUUIDs.append(desc.uuid.uuidString)
            return true
        }

        guard makeTap(CATapDescription(stereoGlobalTapButExcludeProcesses: excluded), bundleIDs: apps.flatMap(\.bundleIDs)) else { return }
        for app in apps {
            guard makeTap(CATapDescription(stereoMixdownOfProcesses: app.processes), bundleIDs: app.bundleIDs) else { return }
        }

        // An aggregate can't contain another: one built on a Multi-Output Device starts but never renders.
        let parts = CA.composition(of: output) ?? (main: outputUID, devices: [[kAudioSubDeviceUIDKey: outputUID]], isStacked: false)
        let stereo = CA.stereoChannels(of: output)
        // A flat aggregate reads the output device's own microphone, which turns on the orange dot. A stacked one leaves
        // it out, but plays on the first two channels only.
        let leavesMicOut = !parts.isStacked && stereo == (0, 1) && !CA.getArray(output, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).isEmpty
        let map = OutputMap(left: stereo.left, right: stereo.right, mirrored: parts.isStacked)
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Otho",
            kAudioAggregateDeviceUIDKey: "tonal.aggregate.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: parts.main,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: parts.isStacked || leavesMicOut,
            kAudioAggregateDeviceTapAutoStartKey: config.waits,
            kAudioAggregateDeviceSubDeviceListKey: parts.devices,
            kAudioAggregateDeviceTapListKey: tapUUIDs.map {
                [kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: $0] as [String: Any]
            },
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(description as CFDictionary, &agg) == noErr else {
            fail("Could not create the output route", new); return
        }
        new.aggregate = agg
        let reported = CA.get(agg, kAudioDevicePropertyNominalSampleRate, default: Float64(48000))
        let rate = reported > 0 ? reported : 48000
        // EQ is in place before the first sample, so the new route is never heard unfiltered.
        let dsp = DSP(sampleRate: rate, strips: tapUUIDs.count)
        dsp.set(config.master)
        for (i, app) in apps.enumerated() {
            dsp.set(app.settings, strip: i + 1)
            // Levelling carries on from what the last route learnt about this app.
            if old != nil, let was = tapKeys.firstIndex(of: app.key) { dsp.seed(self.dsp.history(strip: was + 1), strip: i + 1) }
        }
        if old != nil { dsp.seed(self.dsp.history(strip: 0), strip: 0) }
        dsp.prepare()
        new.dsp = dsp

        let tapCount = tapUUIDs.count, speakers = speakers, played = TimedRing(rate: rate, outRate: VoiceChain.rate)
        let tick = CA.secondsPerTick
        var proc: AudioDeviceIOProcID?
        // No queue: the block runs on Core Audio's own real-time thread.
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, agg, nil) { _, input, _, output, time in
            let frames = Self.render(dsp: dsp, map: map, tapCount: tapCount, input: input, output: output)
            if speakers.isWanted { played.write(dsp.output, channels: 2, frames: frames, at: Double(time.pointee.mHostTime) * tick) }
        }
        guard status == noErr, let proc else { fail("Could not open the output route", new); return }
        new.procID = proc
        guard AudioDeviceStart(agg, proc) == noErr else { fail("Could not start audio", new); return }

        // Hand over once the new route renders: it ramps in while the old one ramps out (~30 ms crossfade). If it
        // hasn't rendered within a second the old one goes anyway; the stall check then deals with the new one. One that
        // waits for sound has nothing to render yet.
        if let old {
            let deadline = Date().addingTimeInterval(config.waits ? 0 : 1)
            while dsp.callbacks == 0, Date() < deadline { usleep(2000) }
            old.teardown()
        }
        route = new
        currentOutput = output
        speakers.follow(played, output: output)
        self.dsp = dsp
        elsewhere = elsewhereNow
        tappedGroups = Dictionary(uniqueKeysWithValues: apps.map { ($0.key, Set($0.processes)) })
        tappedBundleIDs = Self.tapsByBundleID ? Set(apps.flatMap(\.bundleIDs)) : []
        tapKeys = apps.map(\.key)
        lastError = nil
        let outName = CA.getString(output, kAudioObjectPropertyName) ?? outputUID
        Log.info("engine \(old == nil ? "started" : "swapped"): output='\(outName)' sampleRate=\(rate) taps=\(tapCount) " +
                 "ownTaps=\(tapKeys) excludedProcs=\(excluded.count)\(config.waits ? "; waits for sound" : "")")
        CA.listen(agg, kAudioDeviceProcessorOverload) {
            Log.warn("engine: IO overload on aggregate (audio thread missed a deadline); slowest render \(String(format: "%.2f", dsp.slowestRender * 1000)) ms")
            dsp.slowestRender = 0
        }
        onRebuild?()
    }

    private(set) var tapKeys: [String] = []
    private var tappedBundleIDs: Set<String> = []
    private static var tapsByBundleID: Bool { if #available(macOS 26.0, *) { true } else { false } }

    var isRunning: Bool { route?.procID != nil }
    /// Up, but no sound has started it yet.
    var isWaiting: Bool { route?.waits == true && dsp.lastCallback == 0 }
    private var aggregate: AudioObjectID { route?.aggregate ?? AudioObjectID(kAudioObjectUnknown) }

    /// Processes whose output goes to some device other than `output`.
    private static func processesPlayingElsewhere(than output: AudioObjectID) -> Set<AudioObjectID> {
        // A process on a Multi-Output or aggregate device reports the devices inside it, never the device itself.
        let members = Set(CA.outputMembers(of: output)), me = CA.processObject(for: getpid())
        return Set(CA.getArray(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList).filter {
            let devices = CA.getArray($0, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
            return $0 != me && !devices.isEmpty && !devices.contains(output) && (members.isEmpty || !members.isSubset(of: devices))
        })
    }

    /// Whether any of these plays on the output Tonal processes. Sound on another device never wakes the route.
    func hears(_ processes: [AudioObjectID]) -> Bool {
        processes.contains { !elsewhere.contains($0) && CA.get($0, kAudioProcessPropertyIsRunningOutput, default: UInt32(0)) != 0 }
    }
    private var elsewhere: Set<AudioObjectID> = []

    /// True only when what we hear would be wrong: the output moved, the set of tapped apps grew, a
    /// tapped app's process is playing outside its tap, or a process moved to or from another output device.
    /// Helpers that spawn or exit without playing don't count; every rebuild is a short gap in the audio.
    /// - Parameter quiet: Apps turned down, which must not be heard outside their tap even for a moment. Any new process
    ///   of theirs counts, and the rebuild is urgent.
    func rebuildReason(groups: [String: [AudioObjectID]], quiet: Set<String>) -> (text: String, isUrgent: Bool)? {
        let output = CA.defaultOutputDevice
        if output != currentOutput { return ("output device changed", false) }
        // The device switched rate (e.g. another app set 44.1 kHz): filters and ramps must be recomputed.
        let rate = CA.get(aggregate, kAudioDevicePropertyNominalSampleRate, default: Float64(0))
        if rate > 0, rate != sampleRate { return ("sample rate \(sampleRate) → \(rate)", false) }
        let wanted = groups.filter { !$0.value.isEmpty }
        // Only an app that needs a tap and has none matters; one that quit or went back to defaults keeps a
        // harmless tap until the next rebuild.
        let added = Set(wanted.keys).subtracting(tappedGroups.keys)
        if !added.isEmpty { return ("apps need a tap \(added.sorted())", !added.isDisjoint(with: quiet)) }
        for (key, procs) in wanted {
            let tapped = tappedGroups[key] ?? []
            let outside = procs.filter { !tapped.contains($0) && !tappedBundleIDs.contains(CA.getString($0, kAudioProcessPropertyBundleID) ?? "") }
            if quiet.contains(key), !outside.isEmpty { return ("'\(key)' has a new process", true) }
            if outside.contains(where: { CA.get($0, kAudioProcessPropertyIsRunningOutput, default: UInt32(0)) != 0 }) {
                return ("'\(key)' plays outside its tap", false)
            }
        }
        let now = Self.processesPlayingElsewhere(than: output)
        return now != elsewhere ? ("processes on other devices \(elsewhere.count) → \(now.count)", false) : nil
    }

    private var currentOutput = AudioObjectID(kAudioObjectUnknown)

    /// Settings for the running route; no rebuild.
    func update(master: MasterSettings, app: (String) -> StripSettings) {
        dsp.set(master)
        for (i, key) in tapKeys.enumerated() { dsp.set(app(key), strip: i + 1) }
    }

    /// Stops because something failed. Apps then play to the device at their own level, so when Otho was playing them
    /// quieter, the output is turned down first.
    func stepAside(loudness: Double) {
        let wasMuted = Watchdog.liftMute()
        if route != nil || wasMuted { Watchdog.lowerOutput(to: loudness) }
        stop()
    }

    /// Forgets a route whose taps and devices went with coreaudiod. Its ids may already belong to something else.
    func forget() {
        route = nil
        speakers.follow(nil, output: 0)
        tappedGroups = [:]
        tapKeys = []
    }

    /// Steps aside entirely: apps play to the device directly.
    func stop() {
        defer { Watchdog.guardOutput(false) }
        guard let route else { return }
        Log.info("engine stopping: fading out (level=\(route.dsp?.level ?? 0))")
        route.teardown()
        speakers.follow(nil, output: 0)
        self.route = nil
        tappedGroups = [:]
        tapKeys = []
    }

    private static func render(dsp: DSP, map: OutputMap, tapCount: Int,
                               input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>) -> Int {
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outs = UnsafeMutableAudioBufferListPointer(output)
        guard outs.count > 0 else { return 0 }
        let outChannels = Int(max(outs[0].mNumberChannels, 1))
        let frames = min(Int(outs[0].mDataByteSize) / (4 * outChannels), DSP.maxFrames)
        dsp.begin(frames: frames)

        // Taps are the last `tapCount` input buffers; the output device's own inputs (if any) come first.
        let offset = max(ins.count - tapCount, 0)
        for t in 0..<min(tapCount, ins.count) {
            let buf = ins[offset + t]
            guard let data = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let ch = Int(max(buf.mNumberChannels, 1))
            let n = min(frames, Int(buf.mDataByteSize) / (4 * ch))
            if n < frames { dsp.shortBuffers += 1 }
            dsp.add(strip: t, data, channels: ch, frames: n)
        }

        dsp.finish(frames: frames)
        let s = dsp.output

        let total = outs.reduce(0) { $0 + Int($1.mNumberChannels) }
        var first = 0
        for buf in outs {
            let channels = Int(buf.mNumberChannels)
            defer { first += channels }
            guard channels > 0, let out = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let room = Int(buf.mDataByteSize) / (4 * channels), n = min(frames, room)
            map.write(s, frames: n, to: out, channels: channels, first: first, total: total)
            if n < room { (out + n * channels).update(repeating: 0, count: (room - n) * channels) }
        }
        return frames
    }
}
