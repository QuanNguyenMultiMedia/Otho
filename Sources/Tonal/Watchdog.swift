import CoreAudio
import Foundation

/// Fail-silent guard. While Tonal routes audio, apps are muted at the source and only Tonal's output reaches
/// the device. If Tonal dies, Core Audio removes the taps and every app jumps back to full, unprocessed level.
/// A separate watchdog process waits on Tonal's exit and, unless Tonal left a clean-exit marker, mutes the output
/// device at once, so a crash ends in silence instead of a volume jump.
enum Watchdog {
    static let flag = "--watchdog"

    private static func marker(for pid: pid_t) -> URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Tonal")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("clean-exit-\(pid)")
    }

    /// What the watchdog changed, so the next launch can put it back.
    private struct Muted: Codable {
        let device: String
        /// By channel; empty when the mute switch was used.
        var volumes: [UInt32: Float32] = [:]
    }
    private static var mutedFile: URL { marker(for: 0).deletingLastPathComponent().appendingPathComponent("muted.json") }

    /// Tonal side: once audio runs through Tonal again, a mute left by a crash or Force Quit is lifted.
    static func undoMute() {
        guard let data = try? Data(contentsOf: mutedFile) else { return }
        try? FileManager.default.removeItem(at: mutedFile)
        guard let m = try? JSONDecoder().decode(Muted.self, from: data),
              let device = CA.outputDevices.first(where: { CA.getString($0, kAudioDevicePropertyDeviceUID) == m.device }) else { return }
        if m.volumes.isEmpty { _ = set(device, kAudioDevicePropertyMute, channel: 0, UInt32(0)) }
        // A volume someone raised since is theirs.
        for (channel, volume) in m.volumes where volumeOf(device, channel) == 0 {
            _ = set(device, kAudioDevicePropertyVolumeScalar, channel: channel, volume)
        }
        Log.info("lifted the mute left by the last crash")
    }

    private static func set<T: BitwiseCopyable>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, channel: UInt32, _ value: T) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: channel)
        var value = value
        return AudioObjectHasProperty(device, &addr)
            && AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    private static func volumeOf(_ device: AudioObjectID, _ channel: UInt32) -> Float32? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioDevicePropertyScopeOutput, mElement: channel)
        var value: Float32 = 0, size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectHasProperty(device, &addr) && AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr ? value : nil
    }

    /// Tonal side: spawn the watchdog for this process.
    static func spawn() {
        guard let exe = Bundle.main.executablePath else { return }
        clearOldMarkers()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = [flag, String(getpid())]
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
        let files = (try? FileManager.default.contentsOfDirectory(at: mine.deletingLastPathComponent(),
                                                                  includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where file.lastPathComponent.hasPrefix("clean-exit-") {
            // One written in the last minute may belong to a copy that is quitting right now.
            guard let written = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  written.timeIntervalSinceNow < -60 else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Tonal side: call on a deliberate quit, before the route is torn down.
    static func markCleanExit() {
        FileManager.default.createFile(atPath: marker(for: getpid()).path, contents: nil)
        Log.info("clean-exit marker written")
    }

    /// Watchdog side: never returns.
    static func run(guarding pid: pid_t) -> Never {
        Log.info("watchdog running, guarding pid=\(pid)")
        let ended: @Sendable () -> Void = {
            let m = marker(for: pid)
            if FileManager.default.fileExists(atPath: m.path) {
                try? FileManager.default.removeItem(at: m)
                Log.info("guarded pid=\(pid) exited cleanly; watchdog done")
            } else {
                muteOutput(reason: "Tonal pid=\(pid) died without a clean exit")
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

    /// Mutes the default output device; falls back to zero volume on every channel.
    static func muteOutput(reason: String) {
        let device = CA.defaultOutputDevice
        let name = CA.getString(device, kAudioObjectPropertyName) ?? "?"
        // Already muted by its owner: nothing to do, and nothing to lift later.
        if CA.get(device, kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput, default: UInt32(0)) != 0 { return }
        var record = Muted(device: CA.getString(device, kAudioDevicePropertyDeviceUID) ?? "")
        var muted = set(device, kAudioDevicePropertyMute, channel: 0, UInt32(1))
        if !muted {
            for channel: UInt32 in 0...8 {
                guard let was = volumeOf(device, channel), set(device, kAudioDevicePropertyVolumeScalar, channel: channel, Float32(0)) else { continue }
                record.volumes[channel] = was
                muted = true
            }
        }
        if muted { try? JSONEncoder().encode(record).write(to: mutedFile) }
        if muted { Log.error("FAIL-SILENT: muted output '\(name)' — \(reason)") }
        else { Log.error("FAIL-SILENT FAILED: could not mute or zero output '\(name)' — \(reason)") }
    }
}
