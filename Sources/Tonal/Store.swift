import AppKit
import CoreAudio
import ServiceManagement
import SwiftUI
import TonalCore

struct AudioApp: Identifiable, Equatable {
    var id: String { key }
    let key: String
    let name: String
    let icon: NSImage?
    let processes: [AudioObjectID]
    let isPlaying: Bool
    /// Uses the microphone while it plays: a call, whichever app it is in.
    let isCall: Bool

    /// Icons are rebuilt on every read and never compare equal, so they don't count.
    static func == (a: Self, b: Self) -> Bool {
        a.key == b.key && a.name == b.name && a.processes == b.processes && a.isPlaying == b.isPlaying && a.isCall == b.isCall
    }
}

/// The one part of the panel that is open.
enum Expansion: Equatable {
    case output
    case shortcuts
    case headphones
    case app(String)
}

@MainActor
final class Store: ObservableObject {
    @Published var settings: SavedState { didSet { if settings != oldValue { unsaved = true; push() }
        if settings.shortcuts != oldValue.shortcuts { registerShortcuts() } } }
    /// The output Tonal is set up for; its profile is what the panel edits.
    @Published private(set) var output = AudioObjectID(kAudioObjectUnknown)
    @Published private(set) var outputUID = ""
    @Published private(set) var outputs: [OutputDevice] = []
    /// A newer release on GitHub.
    @Published private(set) var update: String?
    /// Shortcuts another app already holds.
    @Published private(set) var takenShortcuts: [ShortcutAction] = []
    var recordingShortcut = false { didSet { if recordingShortcut != oldValue { registerShortcuts() } } }
    private let hotkeys = Hotkeys()
    @Published private(set) var outputName = ""
    @Published var listening = Listening.normal { didSet { if listening != oldValue { push() } } }
    @Published var expanded: Expansion?
    @Published private(set) var faulted = false
    @Published private(set) var apps: [AudioApp] = []
    @Published var error: String?
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            do { launchAtLogin ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { self.error = error.localizedDescription }
        }
    }

    let engine = AudioEngine()
    /// The running route's DSP for the panel, which must not read the engine while a rebuild swaps it.
    @Published private(set) var liveDSP: DSP?
    let catalog = CatalogLoader()
    /// Second instances and snapshots never touch the audio route or the saved settings: two engines tapping at
    /// once mute and re-route each other, which is heard as volume jumps.
    private let isLive: Bool
    private var timer: Timer?
    private var unsaved = false

    init() {
        isLive = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != getpid() }.isEmpty
        let first = CA.defaultOutputDevice
        settings = SavedState.load(from: .standard, currentOutput: CA.getString(first, kAudioDevicePropertyDeviceUID) ?? "")
        Log.info("launch v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "?") live=\(isLive) eq=\(settings.enabled) " +
                 "levels=\(settings.levels) ducks=\(settings.ducks) outputs=\(settings.outputs.count) apps=\(settings.apps.mapValues(\.volume))")
        unsaved = true  // settles settings migrated from 1.0 on the output they were migrated to
        if isLive { Watchdog.spawn() }
        refreshApps()
        refreshOutputs()
        followOutput()
        CA.listen(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in
            Task { @MainActor in self?.followOutput() }
        }
        // Taps and aggregates don't reliably survive sleep or a coreaudiod restart: they can keep running and carry
        // silence. Both get a fresh route.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.recover("woke from sleep") }
        }
        CA.listen(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyServiceRestarted) { [weak self] in
            Task { @MainActor in self?.recover("coreaudiod restarted") }
        }
        hotkeys.onKey = { [weak self] in self?.perform($0, pressed: $1) }
        registerShortcuts()
        if isLive {
            Task { [weak self] in
                while !Task.isCancelled {
                    let found = await UpdateCheck.newerVersion()
                    guard let self else { return }
                    if let found { update = found }
                    try? await Task.sleep(for: .seconds(24 * 3600))
                }
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    #if DEBUG
    /// A store with fixed content for `--snapshot`.
    init(fixture: SavedState, outputUID: String, outputName: String, apps: [AudioApp], outputs: [OutputDevice] = []) {
        self.outputs = outputs
        output = outputs.first?.id ?? 0
        isLive = false
        settings = fixture
        self.outputUID = outputUID
        self.outputName = outputName
        self.apps = apps
        liveDSP = engine.dsp
    }
    #endif

    // MARK: Output

    var profile: OutputProfile {
        get { settings.outputs[outputUID] ?? OutputProfile() }
        set { settings.outputs[outputUID] = newValue }
    }

    /// Switches the Mac's output; `followOutput` then takes up its sound.
    func select(_ device: OutputDevice) {
        guard CA.setDefaultOutput(device.id) else { error = "Could not switch to \(device.name)"; return }
        followOutput()
    }

    private func recover(_ reason: String) {
        Log.info("\(reason); rebuilding the route")
        routeFailures = 0
        retryAt = .distantPast
        followOutput()
        rebuild()
    }

    /// Takes up the default output and the sound saved for it.
    private func followOutput() {
        let device = CA.defaultOutputDevice
        let uid = CA.getString(device, kAudioDevicePropertyDeviceUID) ?? ""
        guard device != output || uid != outputUID else { return }
        listening = .normal
        output = device
        outputUID = uid
        outputName = CA.getString(device, kAudioObjectPropertyName) ?? "Output"
        let p = profile
        Log.info("output '\(outputName)': tone='\(p.tone.name)' correction='\(p.correction?.name ?? "-")' personal=\(p.personal != nil) volume=\(p.volume)")
        rebuild()
    }

    private var masterSettings: MasterSettings {
        let p = profile
        let sound = Sound.output(p, enabled: settings.enabled, listening: listening)
        return MasterSettings(bands: sound.bands, preamp: sound.preamp, volume: Float(p.volume), stage: p.stage,
                              levels: settings.levels, ducks: settings.ducks)
    }

    private func stripSettings(_ key: String) -> StripSettings {
        let a = settings.apps[key] ?? AppSettings()
        return StripSettings(gain: Float(a.volume), bands: settings.enabled ? a.tone?.bands ?? [] : [],
                             isCall: apps.first { $0.key == key }?.isCall ?? false)
    }

    /// Sends the current settings to the running route. Skipped during a rebuild, which ends with a push.
    private func push() {
        guard !rebuilding else { return }
        engine.update(master: masterSettings, app: stripSettings)
    }

    // MARK: EQ

    func displayName(_ p: Preset) -> String {
        guard let saved = (Preset.builtIn + settings.presets).last(where: { $0.name == p.name }) else { return p.name }
        return saved.sameSound(as: p) ? p.name : p.name + " •"
    }

    func savePreset(as name: String) {
        var p = profile.tone
        p.name = name
        settings.presets.removeAll { $0.name == name }
        settings.presets.append(p)
        profile.tone = p
    }

    private func readPreset() -> Preset? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.message = "Choose an AutoEQ ParametricEQ.txt or Equalizer APO file"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: " ParametricEQ", with: "")
        guard let p = Preset.parseAutoEQ(text, name: name) else { error = "No filters found in \(url.lastPathComponent)"; return nil }
        return p
    }

    func importCorrection() {
        if let p = readPreset() { setCorrection(p) }
    }

    func importPreset() {
        guard let p = readPreset() else { return }
        profile.tone = p
        savePreset(as: p.name)
    }

    func exportPreset(_ p: Preset) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(p.name) ParametricEQ.txt"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try p.parametricText.write(to: url, atomically: true, encoding: .utf8) } catch { self.error = error.localizedDescription }
    }

    // MARK: Shortcuts

    private func registerShortcuts() {
        guard isLive else { return }
        takenShortcuts = hotkeys.register(recordingShortcut ? [:] : settings.shortcuts)
    }

    private func perform(_ action: ShortcutAction, pressed: Bool) {
        Log.info("shortcut \(action.rawValue) \(pressed ? "down" : "up")")
        switch action {
        case .toggle: if pressed { settings.enabled.toggle() }
        case .nextPreset:
            guard pressed else { return }
            let all = Preset.builtIn + settings.presets
            let i = all.lastIndex { $0.name == profile.tone.name } ?? -1
            profile.tone = all[(i + 1) % all.count]
        case .original:
            // The listening test has its own comparison.
            if pressed, listening == .normal, settings.enabled { listening = .original }
            if !pressed, listening == .original { listening = .normal }
        }
    }

    func setCorrection(_ p: Preset?) {
        profile.correction = p
        expanded = nil
        Log.info("output '\(outputName)': correction='\(p?.name ?? "-")'")
    }

    /// Fetches the model's profile and applies it to the output that was active when it was picked.
    func applyCorrection(_ headphone: Headphone) async {
        let uid = outputUID
        do {
            let p = try await catalog.profile(for: headphone)
            guard uid == outputUID else { settings.outputs[uid, default: OutputProfile()].correction = p; return }
            setCorrection(p)
            error = nil
        } catch {
            self.error = "Could not download \(headphone.name): \(error.localizedDescription)"
        }
    }

    // MARK: Listening test

    func startTasting() {
        expanded = nil
        listening = .tasting(TasteTest(), .a)
    }

    func answer(_ side: TasteTest.Side?) {
        guard case .tasting(var test, _) = listening else { return }
        test.choose(side)
        if test.isFinished {
            profile.personal = test.result
            Log.info("listening test: \(test.result.map(\.gain))")
            listening = .normal
        } else {
            listening = .tasting(test, .a)
        }
    }

    // MARK: Apps

    func appSettings(_ key: String) -> AppSettings { settings.apps[key] ?? AppSettings() }

    func setApp(_ key: String, _ change: (inout AppSettings) -> Void) {
        var a = appSettings(key)
        change(&a)
        if abs(a.volume - 1) < 0.01 { a.volume = 1 }
        if a.tone?.isFlat == true, a.tone?.name == Preset.flat.name { a.tone = nil }
        let isNew = settings.apps[key] == nil && !a.isDefault
        settings.apps[key] = a.isDefault ? nil : a
        if isNew, rebuilding || !engine.tapKeys.contains(key) {
            Log.info("app '\(key)' gets its own tap")
            rebuild()
        }
    }

    private func needsTap(_ app: AudioApp) -> Bool {
        settings.apps[app.key] != nil || (settings.levels && app.isPlaying) || (settings.ducks && app.isCall)
    }

    private var tapGroups: [String: [AudioObjectID]] {
        Dictionary(uniqueKeysWithValues: apps.filter(needsTap).map { ($0.key, $0.processes) })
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
        guard isLive else { return }
        guard !rebuilding else { rebuildPending = true; return }
        rebuilding = true
        let engine = engine
        let wanted = tapGroups.sorted { $0.key < $1.key }
        let config = RouteConfig(output: output, apps: wanted.map { .init(key: $0.key, processes: $0.value, settings: stripSettings($0.key)) },
                                 master: masterSettings)
        let began = Date()
        engineQueue.async { [weak self] in
            engine.start(config)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                rebuilding = false
                routeStartedAt = Date()
                signalLogged = false
                let ms = Int(Date().timeIntervalSince(began) * 1000)
                if ms > 1000 { Log.warn("engine start took \(ms) ms (coreaudiod slow)") }
                if !engine.isRunning { scheduleRetry() }
                liveDSP = engine.isRunning ? engine.dsp : nil
                push()  // whatever changed while the route was being built
                error = engine.lastError
                if rebuildPending { rebuildPending = false; rebuild() }
            }
        }
    }

    private func tick() {
        refreshApps()
        guard isLive else { return }
        refreshOutputs()
        save()
        followOutput()  // in case the change notification was missed
        guard !rebuilding else { return }
        logDiagnostics()
        guard !faulted, !rebuilding else { return }
        if !engine.isRunning {
            guard Date() >= retryAt else { return }
            Log.warn("engine not running; rebuilding (attempt \(routeFailures + 1))")
            rebuild()
        } else if let reason = engine.rebuildReason(groups: tapGroups) {
            // An app launch spawns its audio processes over a few seconds; wait until the set holds still for a
            // tick so one launch costs one rebuild (each rebuild is a ~0.3 s gap), not one per process.
            let signature = tapGroups.mapValues(Set.init)
            defer { pendingSignature = signature }
            guard signature == pendingSignature else { return }
            Log.info("rebuilding: \(reason)")
            rebuild()
        }
    }

    /// Last moment no app was playing.
    private var restedAt = Date.distantPast
    private var signalLogged = false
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
        let callbacks = d.callbacks, nans = d.nanEvents, limited = d.limitedSamples, short = d.shortBuffers
        d.callbacks = 0; d.nanEvents = 0; d.limitedSamples = 0; d.shortBuffers = 0
        // A route can start without its IOProc ever firing (seen after coreaudiod stalls): that is silence too.
        // While no app plays, Core Audio doesn't run the route at all; that is rest, not a stall.
        if !apps.contains(where: \.isPlaying) { restedAt = Date() }
        if engine.isRunning && callbacks == 0 && Date().timeIntervalSince(max(routeStartedAt, restedAt)) > 2 {
            Log.warn("audio thread stalled: 0 callbacks in the last second")
            dropStalledRoute()
            return
        }
        if d.heardSignal, !signalLogged { Log.info("signal reaches the output"); signalLogged = true }
        if callbacks > 0 { routeFailures = 0 }
        if limited > 0 { Log.info("limiter turned down \(limited) samples") }
        if short > 0 { Log.warn("\(short) tap buffers shorter than the output buffer (drift or underrun)") }
        if nans > 0 || (d.faulted && !faulted) {
            // One glitch recovers on its own (fresh filters, ramp in from silence); repeated glitches latch silent
            // so a broken filter can't keep bursting into the ears.
            let now = Date()
            recentFaults = recentFaults.filter { now.timeIntervalSince($0) < 60 } + [now]
            if recentFaults.count <= 3 {
                Log.warn("glitch: \(nans) non-finite samples; filters reset, ramping back in (\(recentFaults.count)/3 per minute)")
                d.requestRestart()
                return
            }
            faulted = true
            error = "Audio stopped after repeated glitches. Restart to resume."
            Log.error("FAULT: \(nans) non-finite samples, \(recentFaults.count) glitches in a minute; output latched silent until restart")
        }
    }

    private func refreshOutputs() {
        let found = CA.outputDevices.map { OutputDevice(id: $0, name: CA.getString($0, kAudioObjectPropertyName) ?? "Output") }
        if found != outputs { outputs = found }
    }

    private func refreshApps() {
        let running = NSWorkspace.shared.runningApplications
        let regular = running.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
        let myPID = getpid()
        var groups: [String: (app: NSRunningApplication?, procs: [AudioObjectID], playing: Bool, recording: Bool)] = [:]
        for proc in AudioProcess.all() where proc.pid != myPID {
            // Audio often comes from a helper (com.anthropic.claudefordesktop.helper, com.google.Chrome.helper)
            // that macOS lists as its own background app. Its owner is the regular app whose bundle ID is a
            // prefix of the helper's; only when no such app exists does the process stand for itself.
            let owner = regular.filter {
                proc.bundleID == $0.bundleIdentifier! || proc.bundleID.hasPrefix($0.bundleIdentifier! + ".")
            }.max { $0.bundleIdentifier!.count < $1.bundleIdentifier!.count }
                ?? running.first { $0.processIdentifier == proc.pid }
            let key = owner?.bundleIdentifier ?? (proc.bundleID.isEmpty ? "pid:\(proc.pid)" : proc.bundleID)
            var entry = groups[key] ?? (owner, [], false, false)
            entry.procs.append(proc.object)
            entry.playing = entry.playing || proc.isRunningOutput
            entry.recording = entry.recording || proc.isRunningInput
            groups[key] = entry
        }
        let found: [AudioApp] = groups.compactMap { key, g in
            guard g.playing || settings.apps[key] != nil else { return nil }
            let fallbackName = Self.processName(g.procs.first) ?? key.split(separator: ".").last.map(String.init) ?? key
            return AudioApp(key: key, name: g.app?.localizedName ?? fallbackName,
                            icon: g.app?.icon ?? Self.bundleIcon(g.procs.first),
                            processes: g.procs, isPlaying: g.playing, isCall: g.playing && g.recording)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        guard found != apps else { return }
        let calls = apps.filter(\.isCall).map(\.key)
        apps = found
        if case .app(let key) = expanded, !found.contains(where: { $0.key == key }) { expanded = nil }
        if found.filter(\.isCall).map(\.key) != calls { push() }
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

    /// Once a second and on quit, so dragging a slider doesn't write on every step.
    private func save() {
        guard unsaved, isLive else { return }
        settings.save(to: .standard)
        unsaved = false
    }

    func shutdown() {
        Log.info("quit requested")
        save()
        if isLive { Watchdog.markCleanExit() }
        engineQueue.sync { engine.stop() }
        Log.info("stopped; goodbye")
        Log.flush()
    }
}
