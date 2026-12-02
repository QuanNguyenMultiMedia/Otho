import AppKit
import CoreAudio
import ServiceManagement
import SwiftUI

struct AudioApp: Identifiable, Hashable {
    var id: String { key }
    let key: String
    let name: String
    let icon: NSImage?
    let processes: [AudioObjectID]
    let isPlaying: Bool
}

@MainActor
final class Store: ObservableObject {
    @Published var enabled: Bool { didSet { engine.dsp.enabled = enabled; Log.info("EQ \(enabled ? "on" : "off")"); save() } }
    @Published var preset: Preset {
        didSet {
            if preset.name != oldValue.name || preset.bands.count != oldValue.bands.count {
                Log.info("preset '\(preset.name)' preamp=\(preset.preamp) bands=\(preset.bands.map { "\($0.kind.rawValue) \(Int($0.frequency))Hz \($0.gain)dB Q\($0.q)" })")
            }
            applyEQ(); save()
        }
    }
    @Published var master: Double { didSet { engine.dsp.master = Float(master); save() } }
    @Published private(set) var faulted = false
    @Published var appVolumes: [String: Double] { didSet { save() } }
    @Published var userPresets: [Preset] { didSet { save() } }
    @Published private(set) var apps: [AudioApp] = []
    @Published private(set) var outputName = ""
    @Published private(set) var error: String?
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            do { launchAtLogin ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { self.error = error.localizedDescription }
        }
    }

    let engine = AudioEngine()
    /// Snapshot renders and second instances never touch the audio route: two engines tapping at once
    /// mute and re-route each other, which is heard as volume jumps.
    private let routesAudio = !CommandLine.arguments.contains("--snapshot")
        && NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != getpid() }.isEmpty
    private var timer: Timer?
    private let defaults = UserDefaults.standard

    init() {
        let decoder = JSONDecoder()
        enabled = defaults.object(forKey: "enabled") as? Bool ?? true
        master = defaults.object(forKey: "master") as? Double ?? 1
        preset = defaults.data(forKey: "preset").flatMap { try? decoder.decode(Preset.self, from: $0) } ?? Preset.builtIn[0]
        appVolumes = defaults.dictionary(forKey: "appVolumes") as? [String: Double] ?? [:]
        userPresets = defaults.data(forKey: "userPresets").flatMap { try? decoder.decode([Preset].self, from: $0) } ?? []
        engine.dsp.enabled = enabled
        engine.dsp.master = Float(master)
        Log.info("launch v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "?") routesAudio=\(routesAudio) " +
                 "preset='\(preset.name)' master=\(master) eq=\(enabled) appVolumes=\(appVolumes)")
        if routesAudio { Watchdog.spawn() }
        refreshApps()
        rebuild()
        CA.listen(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in
            Task { @MainActor in self?.rebuild() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    // MARK: EQ

    func applyEQ() {
        guard !rebuilding else { return }  // reapplied when the rebuild lands
        engine.dsp.load(preamp: preset.preamp, bands: preset.bands, sampleRate: engine.sampleRate)
    }

    func updateBand(_ band: Band) {
        guard let i = preset.bands.firstIndex(where: { $0.id == band.id }) else { return }
        preset.bands[i] = band
        if !Preset.builtIn.contains(where: { $0.name == preset.name }) || preset.name.hasSuffix("•") { return }
        preset.name += " •"
    }

    func addBand() -> Band? {
        guard preset.bands.count < DSP.maxBands else { return nil }
        let band = Band(kind: .peak, frequency: 1000, gain: 0, q: 1)
        preset.bands.append(band)
        return band
    }

    func removeBand(_ id: UUID) { preset.bands.removeAll { $0.id == id } }

    func saveCurrent(as name: String) {
        var p = preset
        p.name = name
        userPresets.removeAll { $0.name == name }
        userPresets.append(p)
        preset = p
    }

    func importAutoEQ() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.message = "Choose an AutoEQ ParametricEQ.txt file"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: " ParametricEQ", with: "")
        guard let p = Preset.parseAutoEQ(text, name: name) else { error = "No filters found in \(url.lastPathComponent)"; return }
        userPresets.removeAll { $0.name == p.name }
        userPresets.append(p)
        preset = p
    }

    // MARK: Apps

    func setVolume(_ value: Double, for key: String) {
        let wasCustom = isCustom(key)
        appVolumes[key] = abs(value - 1) < 0.01 ? nil : value
        if wasCustom != isCustom(key) {
            Log.info("app '\(key)' volume \(Int(value * 100))% — \(isCustom(key) ? "gets its own tap" : "back to global tap"); rebuilding")
            rebuild()
        } else if !rebuilding { engine.setGain(Float(value), for: key) }
    }

    func volume(for key: String) -> Double { appVolumes[key] ?? 1 }
    private func isCustom(_ key: String) -> Bool { appVolumes[key] != nil }

    private var customGroups: [String: [AudioObjectID]] {
        var groups: [String: [AudioObjectID]] = [:]
        for app in apps where isCustom(app.key) { groups[app.key] = app.processes }
        return groups
    }

    /// Restarts the route after a fault latched it silent.
    func restartAudio() {
        Log.info("user restarted audio after fault")
        faulted = false
        rebuild()
    }

    /// Core Audio calls in `engine.start` block on coreaudiod, sometimes for many seconds; they run on their own
    /// queue so the UI never freezes. While a rebuild is in flight the main thread doesn't touch the engine.
    private let engineQueue = DispatchQueue(label: "tonal.engine", qos: .userInitiated)
    private var rebuilding = false
    private var rebuildPending = false
    private var routeStartedAt = Date.distantPast

    private func rebuild() {
        guard routesAudio else { return }
        guard !rebuilding else { rebuildPending = true; return }
        rebuilding = true
        let engine = engine, groups = customGroups, gains = appVolumes.mapValues { Float($0) }
        let preset = preset, enabled = enabled, master = Float(master)
        let began = Date()
        engineQueue.async { [weak self] in
            engine.start(groups: groups, gains: gains, preset: preset, enabled: enabled, master: master)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                rebuilding = false
                routeStartedAt = Date()
                let ms = Int(Date().timeIntervalSince(began) * 1000)
                if ms > 1000 { Log.warn("engine start took \(ms) ms (coreaudiod slow)") }
                if !engine.isRunning { scheduleRetry() }
                // The route's DSP was configured when the rebuild began; catch up with anything changed since.
                engine.dsp.enabled = enabled
                engine.dsp.master = Float(master)
                applyEQ()
                for (key, value) in appVolumes { engine.setGain(Float(value), for: key) }
                error = engine.lastError
                outputName = CA.getString(CA.defaultOutputDevice, kAudioObjectPropertyName) ?? "Output"
                if rebuildPending { rebuildPending = false; rebuild() }
            }
        }
    }

    private func tick() {
        refreshApps()
        guard routesAudio else { return }
        guard !rebuilding else { return }
        logDiagnostics()
        guard !faulted, !rebuilding else { return }
        if !engine.isRunning {
            guard Date() >= retryAt else { return }
            Log.warn("engine not running; rebuilding (attempt \(routeFailures + 1))")
            rebuild()
        } else if let reason = engine.rebuildReason(groups: customGroups) {
            // An app launch spawns its audio processes over a few seconds; wait until the set holds still for a
            // tick so one launch costs one rebuild (each rebuild is a ~0.3 s gap), not one per process.
            let signature = customGroups.mapValues(Set.init)
            defer { pendingSignature = signature }
            guard signature == pendingSignature else { return }
            Log.info("rebuilding: \(reason)")
            rebuild()
        }
    }

    private var lastMasterLogged = -1.0
    private var lastCallbacks = 0
    private var recentFaults: [Date] = []
    private var pendingSignature: [String: Set<AudioObjectID>] = [:]
    /// Routes that failed to start or never delivered audio, in a row; reset by the first healthy second.
    private var routeFailures = 0
    private var retryAt = Date.distantPast

    /// Wait before the next attempt: 2, 4, 8, 16, then 30 s. Right after login coreaudiod can take ~90 s before a
    /// new route's IOProc fires; retrying every tick never gives it the chance and keeps the audio cutting out.
    nonisolated static func retryDelay(failures: Int) -> TimeInterval {
        min(2 * pow(2, Double(max(failures - 1, 0))), 30)
    }

    private func scheduleRetry() {
        routeFailures += 1
        let delay = Self.retryDelay(failures: routeFailures)
        retryAt = Date().addingTimeInterval(delay)
        Log.warn("route down; apps play directly, retrying in \(Int(delay)) s")
    }

    /// Fails open: a route whose IOProc never runs still mutes every tapped app, so it is torn down and apps play
    /// to the device directly (without EQ) until the retry lands.
    private func dropStalledRoute() {
        rebuilding = true
        scheduleRetry()
        engineQueue.async { [weak self, engine] in
            engine.stop()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                rebuilding = false
                if rebuildPending { rebuildPending = false; rebuild() }
            }
        }
    }

    /// Reads the audio thread's counters once a second, logs anything abnormal, latches faults.
    private func logDiagnostics() {
        let d = engine.dsp
        let callbacks = d.callbacks, nans = d.nanEvents, clips = d.clipSamples, peak = d.peak, short = d.shortBuffers
        d.callbacks = 0; d.nanEvents = 0; d.clipSamples = 0; d.peak = 0; d.shortBuffers = 0
        if master != lastMasterLogged { Log.info("master \(Int(master * 100))%"); lastMasterLogged = master }
        // A route can start without its IOProc ever firing (seen after coreaudiod stalls): that is silence too.
        if engine.isRunning && callbacks == 0 && (lastCallbacks > 0 || Date().timeIntervalSince(routeStartedAt) > 2) {
            lastCallbacks = 0
            Log.warn("audio thread stalled: 0 callbacks in the last second")
            dropStalledRoute()
            return
        }
        if callbacks > 0 { routeFailures = 0 }
        lastCallbacks = callbacks
        if clips > 0 { Log.warn("limiter engaged on \(clips) samples, peak \(String(format: "%.2f", peak))") }
        if short > 0 { Log.warn("\(short) tap buffers shorter than the output buffer (drift or underrun)") }
        if nans > 0 || (d.faulted && !faulted) {
            // One glitch recovers on its own (fresh filters, ramp in from silence); repeated glitches latch silent
            // so a broken filter can't keep bursting into the ears.
            let now = Date()
            recentFaults = recentFaults.filter { now.timeIntervalSince($0) < 60 } + [now]
            if recentFaults.count <= 3 {
                Log.warn("glitch: \(nans) non-finite samples; filters reset, ramping back in (\(recentFaults.count)/3 per minute)")
                d.resetForStart()
                return
            }
            faulted = true
            error = "Audio stopped after repeated glitches. Restart to resume."
            Log.error("FAULT: \(nans) non-finite samples, \(recentFaults.count) glitches in a minute; output latched silent until restart")
        }
    }

    private func refreshApps() {
        let running = NSWorkspace.shared.runningApplications
        let regular = running.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
        let myPID = getpid()
        var groups: [String: (app: NSRunningApplication?, procs: [AudioObjectID], playing: Bool)] = [:]
        for proc in AudioProcess.all() where proc.pid != myPID {
            // Audio often comes from a helper (com.anthropic.claudefordesktop.helper, com.google.Chrome.helper)
            // that macOS lists as its own background app. Its owner is the regular app whose bundle ID is a
            // prefix of the helper's; only when no such app exists does the process stand for itself.
            let owner = regular.filter {
                proc.bundleID == $0.bundleIdentifier! || proc.bundleID.hasPrefix($0.bundleIdentifier! + ".")
            }.max { $0.bundleIdentifier!.count < $1.bundleIdentifier!.count }
                ?? running.first { $0.processIdentifier == proc.pid }
            let key = owner?.bundleIdentifier ?? (proc.bundleID.isEmpty ? "pid:\(proc.pid)" : proc.bundleID)
            var entry = groups[key] ?? (owner, [], false)
            entry.procs.append(proc.object)
            entry.playing = entry.playing || proc.isRunningOutput
            groups[key] = entry
        }
        apps = groups.compactMap { key, g in
            guard g.playing || isCustom(key) else { return nil }
            let fallbackName = Self.processName(g.procs.first) ?? key.split(separator: ".").last.map(String.init) ?? key
            return AudioApp(key: key, name: g.app?.localizedName ?? fallbackName,
                            icon: g.app?.icon ?? Self.bundleIcon(g.procs.first),
                            processes: g.procs, isPlaying: g.playing)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Executable name for processes with no app bundle (afplay, CLI players, simulator apps).
    private static func processName(_ object: AudioObjectID?) -> String? {
        guard let object else { return nil }
        let pid = CA.get(object, kAudioProcessPropertyPID, default: pid_t(-1))
        var buf = [CChar](repeating: 0, count: 256)
        guard pid > 0, proc_name(pid, &buf, 256) > 0 else { return nil }
        return String(cString: buf)
    }

    /// Icon of the .app enclosing the process's executable (simulator apps, helpers launched outside Launch Services).
    private static func bundleIcon(_ object: AudioObjectID?) -> NSImage {
        let fallback = NSWorkspace.shared.icon(for: .applicationBundle)
        guard let object else { return fallback }
        let pid = CA.get(object, kAudioProcessPropertyPID, default: pid_t(-1))
        var buf = [CChar](repeating: 0, count: 4096)
        guard pid > 0, proc_pidpath(pid, &buf, 4096) > 0 else { return fallback }
        var url = URL(fileURLWithPath: String(cString: buf))
        while url.pathComponents.count > 1 {
            if url.pathExtension == "app" { return NSWorkspace.shared.icon(forFile: url.path) }
            url.deleteLastPathComponent()
        }
        return fallback
    }

    // MARK: Persistence

    private func save() {
        let encoder = JSONEncoder()
        defaults.set(enabled, forKey: "enabled")
        defaults.set(master, forKey: "master")
        defaults.set(appVolumes, forKey: "appVolumes")
        defaults.set(try? encoder.encode(preset), forKey: "preset")
        defaults.set(try? encoder.encode(userPresets), forKey: "userPresets")
    }

    func shutdown() {
        Log.info("quit requested")
        if routesAudio { Watchdog.markCleanExit() }
        engineQueue.sync { engine.stop() }
        Log.info("stopped; goodbye")
        Log.flush()
    }
}
