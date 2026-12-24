import CoreAudio
import Foundation
import TonalCore

/// Fail-silent guard. While Tonal routes audio, apps are muted at the source and only Tonal's output reaches
/// the device. If Tonal dies, Core Audio removes the taps and every app jumps back to full, unprocessed level.
/// A separate watchdog process waits on Tonal's exit and, unless Tonal left a clean-exit marker, mutes the output
/// device at once, so a crash ends in silence instead of a volume jump. It then opens Tonal again.
/// After a Force Quit it leaves Tonal closed and turns the output down to the level Tonal played at.
enum Watchdog {
    static let flag = "--watchdog"

    private static func marker(for pid: pid_t) -> URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Tonal")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("clean-exit-\(pid)")
    }

    /// What was changed on an output, so it can be put back.
    private struct Held: Codable {
        let device: String
        /// By channel, as they were; empty when the mute switch was used.
        var volumes: [UInt32: Float32] = [:]
        /// What the volumes were set to; nil after a crash, which sets them to zero.
        var lowered: [UInt32: Float32]?
    }
    static let folder = marker(for: 0).deletingLastPathComponent()
    private static var heldFile: URL { folder.appendingPathComponent("muted.json") }
    private static var held: [Held] {
        get {
            guard let data = try? Data(contentsOf: heldFile) else { return [] }
            // Up to 1.4 the file held a single output.
            return (try? JSONDecoder().decode([Held].self, from: data)) ?? (try? JSONDecoder().decode(Held.self, from: data)).map { [$0] } ?? []
        }
        set {
            if newValue.isEmpty { try? FileManager.default.removeItem(at: heldFile) } else { try? JSONEncoder().encode(newValue).write(to: heldFile, options: .atomic) }
        }
    }

    /// Otho side: lifts the mute left by a crash or Force Quit. Returns whether there was one.
    @discardableResult
    static func liftMute() -> Bool {
        // The watchdog that holds the sound back lets go once this file is gone.
        let wasHeld = (try? FileManager.default.removeItem(at: holdFile)) != nil
        let lifted = putBack { $0.lowered == nil } || wasHeld
        if lifted { Log.info("lifted the mute left by the last crash") }
        return lifted
    }

    /// Otho side: once sound runs through Otho again, an output turned down by `lowerOutput` gets its volume back.
    static func raiseOutput() {
        if putBack({ $0.lowered != nil }) { Log.info("output volume back to where it was") }
    }

    /// Entries for an output that isn't connected wait until it is.
    private static func putBack(_ isWanted: (Held) -> Bool) -> Bool {
        let all = held
        guard all.contains(where: isWanted) else { return false }
        let devices = Dictionary(CA.outputDevices.map { (CA.getString($0, kAudioDevicePropertyDeviceUID) ?? "", $0) }, uniquingKeysWith: { a, _ in a })
        var left: [Held] = [], found = false
        for entry in all {
            guard isWanted(entry), let device = devices[entry.device] else { left.append(entry); continue }
            found = true
            if entry.volumes.isEmpty { _ = set(device, kAudioDevicePropertyMute, channel: 0, UInt32(0)) }
            // A volume someone changed since is theirs.
            for (channel, volume) in entry.volumes {
                guard let now = volumeOf(device, channel), abs(now - (entry.lowered?[channel] ?? 0)) < 0.01 else { continue }
                _ = set(device, kAudioDevicePropertyVolumeScalar, channel: channel, volume)
            }
        }
        if found { held = left }
        return found
    }

    /// Otho side: turns the output down to `loudness` of its level before apps play to it directly.
    static func lowerOutput(to loudness: Double) {
        guard loudness < 0.5 else { return }
        for device in parts(of: output) {
            guard let uid = CA.getString(device, kAudioDevicePropertyDeviceUID), !held.contains(where: { $0.device == uid }) else { continue }
            var entry = Held(device: uid, lowered: [:])
            for channel: UInt32 in 0...8 {
                guard let was = volumeOf(device, channel) else { continue }
                // Decibels where the output has them: its 0 to 1 scale follows a curve of its own.
                let level = volumeOf(device, channel, kAudioDevicePropertyVolumeDecibels)
                let isSet = level.map { set(device, kAudioDevicePropertyVolumeDecibels, channel: channel, max($0 + Float32(20 * log10(max(loudness, 1e-4))), -96)) } ?? false
                guard isSet || set(device, kAudioDevicePropertyVolumeScalar, channel: channel, was * Float32(loudness)) else { continue }
                entry.volumes[channel] = was
                entry.lowered?[channel] = volumeOf(device, channel) ?? was * Float32(loudness)
            }
            guard !entry.volumes.isEmpty else { continue }
            held.append(entry)
            Log.warn("turned '\(CA.getString(device, kAudioObjectPropertyName) ?? "?")' down to \(Int(loudness * 100))%, so apps don't jump in level")
        }
    }

    private static var output: AudioObjectID {
        #if DEBUG
        // Tests another output's controls without playing on it.
        if let uid = ProcessInfo.processInfo.environment["OTHO_OUTPUT"], let device = CA.outputDevices.first(where: { CA.getString($0, kAudioDevicePropertyDeviceUID) == uid }) { return device }
        #endif
        return CA.defaultOutputDevice
    }

    /// A Multi-Output Device has no volume or mute of its own; the devices in it do.
    private static func parts(of device: AudioObjectID) -> [AudioObjectID] {
        let members = CA.outputMembers(of: device)
        return members.isEmpty ? [device] : members
    }

    /// Whether every output in use can be turned down. HDMI and some USB outputs can't.
    private static var canLower: Bool {
        parts(of: output).allSatisfy { device in
            (UInt32(0)...8).contains { channel in
                var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioDevicePropertyScopeOutput, mElement: channel)
                var settable = DarwinBoolean(false)
                return AudioObjectHasProperty(device, &addr) && AudioObjectIsPropertySettable(device, &addr, &settable) == noErr && settable.boolValue
            }
        }
    }

    // MARK: Outputs without a mute

    private static var holdFile: URL { folder.appendingPathComponent("holding") }

    /// Watchdog side: silences every app at its source, for an output that has no mute or volume. Ends this process once
    /// `liftMute` is called, here or by an Otho opened while the alert is up.
    private static func holdApps() -> Bool {
        let all = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        all.muteBehavior = .muted
        all.isPrivate = true
        all.name = "Otho"
        var tap = AudioObjectID(kAudioObjectUnknown)
        let status = AudioHardwareCreateProcessTap(all, &tap)
        guard status == noErr else { Log.error("could not hold the apps silent (\(status))"); return false }
        FileManager.default.createFile(atPath: holdFile.path, contents: nil)
        Log.info("holding the apps silent: this output has no mute")
        Thread.detachNewThread {
            while FileManager.default.fileExists(atPath: holdFile.path) { usleep(100_000) }
            AudioHardwareDestroyProcessTap(tap)
            Log.info("apps play again")
            Log.flush()
            exit(0)
        }
        return true
    }

    private static func set<T: BitwiseCopyable>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, channel: UInt32, _ value: T) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: channel)
        var value = value
        return AudioObjectHasProperty(device, &addr)
            && AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    private static func volumeOf(_ device: AudioObjectID, _ channel: UInt32, _ selector: AudioObjectPropertySelector = kAudioDevicePropertyVolumeScalar) -> Float32? {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: channel)
        var value: Float32 = 0, size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectHasProperty(device, &addr) && AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr ? value : nil
    }

    /// Otho side: spawn the watchdog for this process.
    static func spawn() {
        clearOldMarkers()
        guardOutput(false)
        CrashMarker.install(at: crashMarker(for: getpid()))
        launch()
    }

    private static func crashMarker(for pid: pid_t) -> URL { folder.appendingPathComponent("crashed-\(pid)") }

    private static func launch() {
        guard let exe = Bundle.main.executablePath else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = [flag, String(getpid())]
        // It only ends before Otho when something ends it.
        p.terminationHandler = { _ in
            Log.warn("watchdog ended; starting another")
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { launch() }
        }
        do {
            try p.run()
            Log.info("watchdog spawned pid=\(p.processIdentifier) guarding pid=\(getpid())")
        } catch {
            Log.error("watchdog failed to spawn: \(error.localizedDescription)")
        }
    }

    /// A shutdown can end the watchdog before it takes its marker away. macOS reuses process ids, so a marker left
    /// behind would one day pass a crash off as a clean exit.
    private static func clearOldMarkers() {
        let mine = marker(for: getpid())
        try? FileManager.default.removeItem(at: mine)
        try? FileManager.default.removeItem(at: crashMarker(for: getpid()))
        let files = (try? FileManager.default.contentsOfDirectory(at: mine.deletingLastPathComponent(),
                                                                  includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where file.lastPathComponent.hasPrefix("clean-exit-") || file.lastPathComponent.hasPrefix("crashed-") {
            // One written in the last minute may belong to a copy that is quitting right now.
            guard let written = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  written.timeIntervalSinceNow < -60 else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Otho side: whether a crash now would make the apps jump in level. While it wouldn't, the clean-exit marker is there.
    static func guardOutput(_ on: Bool) {
        guard !isQuitting else { return }
        let file = marker(for: getpid())
        if on { try? FileManager.default.removeItem(at: file) } else { FileManager.default.createFile(atPath: file.path, contents: nil) }
    }

    /// A route still being built must not take the marker away again.
    private static var isQuitting = false

    /// Otho side: call on a deliberate quit, before the route is torn down.
    static func markCleanExit() {
        guardOutput(false)
        isQuitting = true
        Log.info("clean-exit marker written")
    }

    /// Watchdog side: never returns.
    static func run(guarding pid: pid_t) -> Never {
        // Whatever ends Otho by name also reaches this process, which must outlive it.
        for sent in [SIGTERM, SIGINT, SIGHUP] { signal(sent, SIG_IGN) }
        Log.info("watchdog running, guarding pid=\(pid)")
        let ended: @Sendable () -> Void = {
            let m = marker(for: pid)
            let hasCrashed = (try? FileManager.default.removeItem(at: crashMarker(for: pid))) != nil
            if FileManager.default.fileExists(atPath: m.path) {
                try? FileManager.default.removeItem(at: m)
                Log.info("guarded pid=\(pid) exited cleanly; watchdog done")
            } else if hasCrashed {
                let isHeld = !muteOutput(reason: "Otho pid=\(pid) crashed") && holdApps()
                reopen(isHeld: isHeld)
                if isHeld { return }
            } else {
                Log.info("guarded pid=\(pid) was force quit")
                if matchLevel() { return }
            }
            Log.flush()
            exit(0)
        }
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler(handler: ended)
        source.resume()
        // The process may already be gone before the source armed.
        if kill(pid, 0) != 0 { source.setEventHandler {}; ended() }
        dispatchMain()
    }

    /// After a Force Quit the apps play directly, so the output takes over the level Otho played at. Returns whether the
    /// apps are held silent instead.
    private static func matchLevel() -> Bool {
        let uid = CA.getString(output, kAudioDevicePropertyDeviceUID) ?? ""
        let settings = SavedState.load(from: .standard, currentOutput: uid)
        let loudness = Sound.loudness(settings.outputs[uid] ?? OutputProfile(), enabled: settings.enabled)
        guard loudness < 0.5, !canLower else { lowerOutput(to: loudness); return false }
        guard holdApps() else { return false }
        if ask("Otho was closed", "Your Mac is muted, because its sound would be much louder without Otho. Turn your speakers down before you unmute.",
               yes: "Unmute", no: "Open Otho") || !open() { liftMute() }
        return true
    }

    /// The system's own alert: there is no Otho window left to say it in.
    private static func ask(_ title: String, _ text: String, yes: String, no: String) -> Bool {
        var answer: CFOptionFlags = 0
        CFUserNotificationDisplayAlert(0, kCFUserNotificationCautionAlertLevel, nil, nil, nil, title as CFString, text as CFString,
                                       yes as CFString, no as CFString, nil, &answer)
        return answer & 3 == kCFUserNotificationDefaultResponse
    }

    @discardableResult
    private static func open() -> Bool {
        // By path: another copy may have the same bundle ID.
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = [Bundle.main.bundlePath]
        do { try open.run() } catch { Log.error("could not reopen Otho: \(error.localizedDescription)"); return false }
        open.waitUntilExit()
        Log.info("reopened Otho (status \(open.terminationStatus))")
        return open.terminationStatus == 0
    }

    /// Brings Otho back, which lifts the mute. Twice within a minute it would only crash again, so the person decides.
    private static func reopen(isHeld: Bool) {
        let file = folder.appendingPathComponent("reopened")
        let last = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        if abs(last.timeIntervalSinceNow) > 60 {
            FileManager.default.createFile(atPath: file.path, contents: nil)
            if open() { return }
        }
        guard isHeld || held.contains(where: { $0.lowered == nil }) else { return }
        Log.error("Otho is not coming back; asking whether to unmute")
        let unmute = isHeld ? "Turn your speakers down before you unmute. To unmute later, open Otho." : "Turn the volume down before you unmute."
        if ask("Otho stopped working", "Your Mac is muted, so the sound didn't get louder all at once. \(unmute)", yes: "Unmute", no: "Keep Muted") { liftMute() }
    }

    /// Mutes the default output; falls back to zero volume on every channel. False when some output has neither.
    private static func muteOutput(reason: String) -> Bool {
        var isSilent = true
        for device in parts(of: output) {
            let name = CA.getString(device, kAudioObjectPropertyName) ?? "?"
            // Already muted by its owner: nothing to do, and nothing to lift later.
            if CA.get(device, kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput, default: UInt32(0)) != 0 { continue }
            var record = Held(device: CA.getString(device, kAudioDevicePropertyDeviceUID) ?? "")
            var muted = set(device, kAudioDevicePropertyMute, channel: 0, UInt32(1))
            if !muted {
                for channel: UInt32 in 0...8 {
                    guard let was = volumeOf(device, channel), set(device, kAudioDevicePropertyVolumeScalar, channel: channel, Float32(0)) else { continue }
                    record.volumes[channel] = was
                    muted = true
                }
            }
            if muted {
                held = held.filter { $0.device != record.device || $0.lowered != nil } + [record]
                Log.error("FAIL-SILENT: muted output '\(name)' — \(reason)")
            } else {
                isSilent = false
                Log.error("output '\(name)' has no mute or volume — \(reason)")
            }
        }
        return isSilent
    }
}
