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

    /// Tonal side: spawn the watchdog for this process.
    static func spawn() {
        guard let exe = Bundle.main.executablePath else { return }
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

    /// Tonal side: call on a deliberate quit, before the route is torn down.
    static func markCleanExit() {
        FileManager.default.createFile(atPath: marker(for: getpid()).path, contents: nil)
        Log.info("clean-exit marker written")
    }

    /// Watchdog side: never returns.
    static func run(guarding pid: pid_t) -> Never {
        Log.info("watchdog running, guarding pid=\(pid)")
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler {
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
        source.resume()
        // The process may already be gone before the source armed.
        if kill(pid, 0) != 0 { source.setEventHandler {}; muteOutput(reason: "Tonal pid=\(pid) gone before watchdog armed"); Log.flush(); exit(0) }
        dispatchMain()
    }

    /// Mutes the default output device; falls back to zero volume on every channel.
    static func muteOutput(reason: String) {
        let device = CA.defaultOutputDevice
        let name = CA.getString(device, kAudioObjectPropertyName) ?? "?"
        var muted = false
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput,
                                              mElement: kAudioObjectPropertyElementMain)
        var one: UInt32 = 1
        if AudioObjectHasProperty(device, &addr),
           AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &one) == noErr {
            muted = true
        }
        if !muted {
            for channel: UInt32 in 0...8 {
                var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                                   mScope: kAudioDevicePropertyScopeOutput, mElement: channel)
                var zero: Float32 = 0
                if AudioObjectHasProperty(device, &a),
                   AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &zero) == noErr {
                    muted = true
                }
            }
        }
        if muted { Log.error("FAIL-SILENT: muted output '\(name)' — \(reason)") }
        else { Log.error("FAIL-SILENT FAILED: could not mute or zero output '\(name)' — \(reason)") }
    }
}
