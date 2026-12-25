import AppKit
import Combine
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
    case sounds
    case shortcuts
    case headphones
    case tips
    case microphone
    case voice
    case app(String)
}

@MainActor
final class Store: ObservableObject {
    @Published var settings: SavedState { didSet { if settings != oldValue { unsaved = true; push(); remember(oldValue) }
        if settings.shortcuts != oldValue.shortcuts { registerShortcuts() }
        microphone.apply(settings.microphone) } }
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
    @Published var outputName = ""
    @Published var listening = Listening.normal { didSet { if listening != oldValue { push() } } }
    @Published var expanded: Expansion?
    @Published private(set) var faulted = false
    @Published var apps: [AudioApp] = []
    @Published var error: Problem?
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    /// macOS hasn't let Tonal hear the apps yet. No route runs, so they play as if Tonal weren't there.
    @Published private(set) var needsPermission = false

    let engine: AudioEngine
    let microphone: Microphone
    private var microphoneChanges: AnyCancellable?
    /// The running route's DSP for the panel, which must not read the engine while a rebuild swaps it.
    @Published private(set) var liveDSP: DSP?
    let catalog = CatalogLoader()
    /// Second instances and snapshots never touch the audio route or the saved settings: two engines tapping at
    /// once mute and re-route each other, which is heard as volume jumps.
    private let isLive: Bool
    private var timer: Timer?
    private var unsaved = false
    var onPermissionAnswer: (() -> Void)?

    init() {
        engine = AudioEngine()
        microphone = Microphone(speakers: engine.speakers)
        isLive = Self.isOnlyCopy()
        let first = CA.defaultOutputDevice
        settings = SavedState.load(from: .standard, currentOutput: CA.getString(first, kAudioDevicePropertyDeviceUID) ?? "")
        settings.nameCustomSounds()
        Log.info("launch v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "?") live=\(isLive) eq=\(settings.enabled) " +
                 "levels=\(settings.levels) ducks=\(settings.ducks) outputs=\(settings.outputs.count) apps=\(settings.apps.mapValues(\.volume))")
        unsaved = true  // settles settings migrated from 1.0 on the output they were migrated to
        if isLive {
            Watchdog.spawn()
            let permission = CapturePermission.status
            needsPermission = permission != .granted
            // No route will come to lift it.
            if needsPermission { Watchdog.liftMute() }
            // A new listener is told why first.
            if permission == .unasked, settings.isWelcomed { askPermission() }
        }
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
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sleepAskedAt = ProcessInfo.processInfo.systemUptime }
        }
        // Another user's session had the output.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.recover("user switched back") }
        }
        // A new process of a muted app is heard until it is tapped.
        CA.listen(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList) { [weak self] in
            MainActor.assumeIsolated { self?.tickSoon() }
        }
        CA.listen(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyServiceRestarted) { [weak self] in
            Task { @MainActor in self?.recover("coreaudiod restarted", isLost: true) }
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
        // In every mode, so an open file dialog or menu doesn't stop it.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        watchMicrophone()
        // macOS slows down an app without windows, and with it the checks that keep the sound going.
        if isLive { activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Processing audio") }
    }
    private var activity: NSObjectProtocol?

    private func watchMicrophone() {
        microphoneChanges = microphone.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        guard isLive else { return }
        microphone.apply(settings.microphone)
        microphone.check()
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
            CA.listen(AudioObjectID(kAudioObjectSystemObject), selector) { [weak self] in MainActor.assumeIsolated { self?.microphone.check() } }
        }
    }

    /// Once refused, macOS answers for the person without asking again.
    func askPermission() { CapturePermission.request { [weak self] in self?.onPermissionAnswer?() } }

    /// A lock that macOS drops with the process, however it ends. Two copies opened at once can't both stand back.
    private static func isOnlyCopy() -> Bool {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").filter { $0.processIdentifier != getpid() }
        let file = open(Watchdog.folder.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
        guard file >= 0 else { return others.isEmpty }
        guard flock(file, LOCK_EX | LOCK_NB) == 0 else { close(file); return false }
        // Copies from before the lock.
        return !others.contains { $0.executableURL?.lastPathComponent == "Tonal" }
    }

    #if DEBUG
    /// A store with fixed content for `--snapshot`.
    init(fixture: SavedState, outputUID: String, outputName: String, apps: [AudioApp], outputs: [OutputDevice] = [], needsPermission: Bool = false) {
        engine = AudioEngine()
        microphone = Microphone(speakers: engine.speakers)
        self.needsPermission = needsPermission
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

    /// - Parameter isLost: coreaudiod is gone, and the route with it.
    private func recover(_ reason: String, isLost: Bool = false) {
        Log.info("\(reason); rebuilding the route")
        resetRetry()
        isRouteSuspect = true
        if isLost { isRouteLost = true; microphone.forget() }
        followOutput()
        rebuild()
    }

    /// Takes up the default output and the sound saved for it.
    private func followOutput() {
        let device = CA.defaultOutputDevice
        let uid = CA.getString(device, kAudioDevicePropertyDeviceUID) ?? ""
        guard device != output || uid != outputUID else { return }
        listening = .normal
        pausedTest = nil
        output = device
        outputUID = uid
        resetRetry()
        outputListeners.forEach { $0() }
        outputListeners = [(kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal), (kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal),
                           (kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput)].map { selector, scope in
            CA.listen(device, selector, scope: scope) { [weak self] in MainActor.assumeIsolated { self?.tickSoon() } }
        }
        outputName = CA.getString(device, kAudioObjectPropertyName) ?? "Output"
        let p = profile
        Log.info("output '\(outputName)': tone='\(p.tone.name)' correction='\(p.correction?.name ?? "-")' personal=\(p.personal != nil) volume=\(p.volume)")
        rebuild()
    }

    private var outputListeners: [() -> Void] = []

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

    /// True once a sound differs from the one kept under its name.
    func isEdited(_ p: Preset) -> Bool {
        (Preset.builtIn + settings.presets).last { $0.name == p.name }.map { !$0.sameSound(as: p) } ?? false
    }

    /// The curve was changed by hand.
    func shape(_ p: Preset) { profile.shape(p) }

    func pick(_ p: Preset) { profile.pick(p) }

    private func savePreset(as name: String) {
        guard !name.isEmpty else { return }
        var p = profile.tone
        p.name = name
        settings.presets.removeAll { $0.name == name }
        settings.presets.append(p)
        profile.tone = p
    }

    /// Never writes over another sound: a name that is taken gets a number.
    func addPreset(named typed: String) {
        savePreset(as: Preset.freeName(typed.trimmingCharacters(in: .whitespacesAndNewlines), among: [OutputProfile.customName] + (Preset.builtIn + settings.presets).map(\.name)))
    }

    /// The curve stays on; only its place in the menu goes.
    func deletePreset(_ name: String) { settings.presets.removeAll { $0.name == name } }

    // MARK: Undo

    private var undone: [OutputProfile] = []
    private var history: [(output: String, was: OutputProfile)] = []
    private var editedAt = Date.distantPast
    private var stepping = false

    /// One step per drag or pick, not one per mouse move.
    private func remember(_ old: SavedState) {
        guard !stepping, let was = old.outputs[outputUID] ?? (settings.outputs[outputUID] == nil ? nil : OutputProfile()),
              was.tone != profile.tone else { return }
        if Date().timeIntervalSince(editedAt) > 0.5 { history = history.suffix(99) + [(outputUID, was)] }
        editedAt = Date()
        undone = []
    }

    func undo() {
        guard let i = history.lastIndex(where: { $0.output == outputUID }) else { return }
        undone.append(profile)
        step(to: history.remove(at: i).was)
    }

    func redo() {
        guard let next = undone.popLast() else { return }
        history.append((outputUID, profile))
        step(to: next)
    }

    /// The sound alone: the volume and the headphones stay as they are.
    private func step(to past: OutputProfile) {
        stepping = true
        profile.takeSound(of: past)
        stepping = false
        editedAt = .distantPast
    }

    private func readPreset() -> Preset? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.message = "Choose an AutoEQ ParametricEQ.txt or Equalizer APO file"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        // Room EQ Wizard and Equalizer APO on Windows also write UTF-16 and Latin-1.
        var encoding = String.Encoding.utf8
        guard let text = (try? String(contentsOf: url, usedEncoding: &encoding)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else {
            error = "Could not read \(url.lastPathComponent)"
            return nil
        }
        let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: " ParametricEQ", with: "")
        guard let p = Preset.parseAutoEQ(text, name: name) else { error = "No filters found in \(url.lastPathComponent)"; return nil }
        return p
    }

    func importCorrection() {
        if let p = readPreset() { setCorrection(p) }
    }

    func importPreset() {
        guard let p = readPreset() else { return }
        pick(p)
        savePreset(as: p.name == OutputProfile.customName ? "\(p.name) 2" : p.name)
    }

    func exportPreset(_ p: Preset) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(p.name == OutputProfile.customName ? outputName : p.name) ParametricEQ.txt"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try p.parametricText.write(to: url, atomically: true, encoding: .utf8) } catch { self.error = Problem(error.localizedDescription) }
    }

    // MARK: Shortcuts

    private func registerShortcuts() {
        guard isLive else { return }
        // A held key that is taken away never reports its release.
        if listening == .original { listening = .normal }
        takenShortcuts = hotkeys.register(recordingShortcut ? [:] : settings.shortcuts)
    }

    private func perform(_ action: ShortcutAction, pressed: Bool) {
        Log.info("shortcut \(action.rawValue) \(pressed ? "down" : "up")")
        switch action {
        case .toggle: if pressed { settings.enabled.toggle() }
        case .nextPreset:
            guard pressed else { return }
            let all = Preset.builtIn + (profile.custom.map { [$0] } ?? []) + settings.presets
            let i = all.lastIndex { $0.name == profile.tone.name } ?? -1
            pick(all[(i + 1) % all.count].following(profile.tone))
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

    // MARK: Panel

    private var pausedTest: Listening?

    func panelOpened() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
        if let test = pausedTest { listening = test; pausedTest = nil }
    }

    /// The comparison must not stay in the ears, but its answers are kept: changing the song closes the panel.
    func panelClosed() {
        if case .tasting = listening { pausedTest = listening }
        listening = .normal
        if expanded == .sounds { expanded = nil }
        if !rebuilding { error = standingProblem }
    }

    func setLaunchAtLogin(_ on: Bool) {
        // Opened from the download, macOS runs a temporary copy that is gone at the next login.
        if on, Bundle.main.bundlePath.contains("/AppTranslocation/") {
            error = "Move Otho to the Applications folder first."
            return
        }
        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() } catch { self.error = Problem(error.localizedDescription) }
        if on, SMAppService.mainApp.status == .requiresApproval { error = Problem("Allow Otho under Login Items to open it at login.", page: .loginItems) }
        launchAtLogin = SMAppService.mainApp.status == .enabled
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

    /// Tries an output again after giving up on it.
    func retryRoute() { recover("user asked to try again") }

    /// Something failed and Otho isn't in the sound.
    var isAside: Bool { needsPermission || faulted || retry.gaveUp }
    private var standingProblem: Problem? { faulted ? .faulted : retry.gaveUp ? .unusableOutput : engine.lastError }

    /// Core Audio calls in `engine.start` block on coreaudiod, sometimes for many seconds; they run on their own
    /// queue so the UI never freezes. While a rebuild is in flight the main thread doesn't touch the engine.
    private let engineQueue = DispatchQueue(label: "tonal.engine", qos: .userInitiated)
    private var rebuilding = false
    private var rebuildPending = false
    /// Times that stand still while the Mac sleeps, as the audio thread's do.
    private var routeStartedAt: TimeInterval = 0
    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    /// What the next rebuild must know about the route it replaces.
    private var isRouteSuspect = false
    private var isRouteLost = false
    private var sleepAskedAt = -TimeInterval.infinity

    private func rebuild() {
        guard isLive, !needsPermission else { return }
        guard !rebuilding else { rebuildPending = true; return }
        rebuilding = true
        let engine = engine
        // An app with settings of its own keeps a tap while it isn't running, so its first sound is already in it.
        let wanted = settings.apps.mapValues { _ in [AudioObjectID]() }.merging(tapGroups) { $1 }.sorted { $0.key < $1.key }
        let waits = shouldRest
        let config = RouteConfig(output: output, apps: wanted.map { .init(key: $0.key, processes: $0.value, bundleIDs: bundleIDs(of: $0.key), settings: stripSettings($0.key)) },
                                 master: masterSettings, loudness: Sound.loudness(profile, enabled: settings.enabled), replacesDead: isRouteSuspect, waits: waits)
        let isLost = isRouteLost
        isRouteSuspect = false
        isRouteLost = false
        let began = Date()
        engineQueue.async { [weak self] in
            if isLost { engine.forget() }
            engine.start(config)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                rebuilding = false
                routeStartedAt = uptime
                signalLogged = false
                let ms = Int(Date().timeIntervalSince(began) * 1000)
                if ms > 1000 { Log.warn("engine start took \(ms) ms (coreaudiod slow)") }
                if engine.keptOldRoute {
                    swapRetry.failed()
                    retryAt = Date().addingTimeInterval(swapRetry.delay)
                } else if engine.isRunning {
                    swapRetry = RouteRetry()
                    faulted = false
                    Watchdog.liftMute()
                } else { scheduleRetry() }
                liveDSP = engine.isRunning ? engine.dsp : nil
                push()  // whatever changed while the route was being built
                error = standingProblem
                if rebuildPending { rebuildPending = false; rebuild() }
            }
        }
    }

    private func tick() {
        refreshApps()
        guard isLive else { return }
        refreshOutputs()
        microphone.check()
        save()
        followOutput()  // in case the change notification was missed
        guard !rebuilding else { return }
        checkPermission()
        guard !needsPermission, !rebuilding else { return }
        var ask = settings.donationAsk
        ask.ran(on: .now)
        if ask != settings.donationAsk { settings.donationAsk = ask }  // once a day, not once a second
        logDiagnostics()
        guard !faulted, !rebuilding, Date() >= retryAt else { return }
        let signature = tapGroups.mapValues(Set.init)
        defer { pendingSignature = signature }
        if !engine.isRunning {
            guard !retry.gaveUp else { return }
            Log.warn("engine not running; rebuilding (attempt \(retry.failures + 1))")
            rebuild()
        } else if let reason = engine.rebuildReason(groups: tapGroups, quiet: Set(settings.apps.filter { $0.value.volume < 0.5 }.keys)) {
            // An app launch spawns its audio processes over a few seconds; wait until the set holds still for a
            // tick so one launch costs one rebuild (each rebuild is a ~0.3 s gap), not one per process.
            guard signature == pendingSignature || reason.isUrgent else { return }
            Log.info("rebuilding: \(reason.text)")
            rebuild()
        }
    }

    private var isTickDue = false

    /// A check ahead of the timer. macOS sends several changes at a time; they share one.
    private func tickSoon() {
        guard isLive, !isTickDue else { return }
        isTickDue = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.isTickDue = false
            self?.tick()
        }
    }

    /// Follows the switch in System Settings both ways.
    private func checkPermission() {
        let missing = CapturePermission.status != .granted
        guard missing != needsPermission else { return }
        needsPermission = missing
        Log.info("audio permission \(missing ? "missing; apps play directly" : "granted")")
        missing ? onEngine { Watchdog.liftMute(); $0.stop() } : recover("permission granted")
    }

    /// Runs a change to the route that isn't a rebuild.
    private func onEngine(_ work: @escaping @Sendable (AudioEngine) -> Void) {
        rebuilding = true
        engineQueue.async { [weak self, engine] in
            work(engine)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                rebuilding = false
                routeStartedAt = uptime
                liveDSP = engine.isRunning ? engine.dsp : nil
                push()
                if rebuildPending { rebuildPending = false; rebuild() }
            }
        }
    }

    private var shouldRest: Bool {
        let transport = CA.get(output, kAudioDevicePropertyTransportType, default: UInt32(0))
        return RestRule.shouldRest(silent: uptime - playedAt,
                                   userIdle: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!),
                                   isBluetooth: transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE)
    }

    /// The bundle IDs an app plays under, helpers included. Kept, so a helper is known before it starts again.
    private var helpers = UserDefaults.standard.dictionary(forKey: "helpers") as? [String: [String]] ?? [:]

    private func bundleIDs(of key: String) -> [String] { key.hasPrefix("pid:") ? [] : [key] + (helpers[key] ?? []) }

    private func learnHelper(_ id: String, of key: String) {
        // Apple's WebKit helpers are shared by every app that uses them.
        guard isLive, settings.apps[key] != nil, id.hasPrefix(key + "."), helpers[key]?.contains(id) != true else { return }
        helpers[key, default: []].append(id)
        UserDefaults.standard.set(helpers, forKey: "helpers")
    }

    /// Last moment an app was playing.
    private var playedAt = ProcessInfo.processInfo.systemUptime
    /// Last moment no app was playing.
    private var restedAt: TimeInterval = 0
    private var signalLogged = false
    private var recentFaults: [Date] = []
    private var pendingSignature: [String: Set<AudioObjectID>] = [:]
    /// Routes that failed to start or never delivered audio, in a row; reset by the first healthy second.
    @Published private(set) var retry = RouteRetry()
    /// Swaps that failed while the route before them played on.
    private var swapRetry = RouteRetry()
    private var retryAt = Date.distantPast

    private func resetRetry() {
        if retry.failures > 0 { retry = RouteRetry() }
        swapRetry = RouteRetry()
        retryAt = .distantPast
    }

    private func scheduleRetry() {
        retry.failed()
        retryAt = Date().addingTimeInterval(retry.delay)
        if retry.gaveUp {
            Log.error("route failed \(retry.failures) times on '\(outputName)'; apps play directly until the output changes")
            error = standingProblem
        } else {
            Log.warn("route down; apps play directly, retrying in \(Int(retry.delay)) s")
        }
    }

    /// Fails open: a route whose IOProc never runs still mutes every tapped app, so it is torn down and apps play
    /// to the device directly (without EQ) until the retry lands.
    private func dropStalledRoute() {
        scheduleRetry()
        let loudness = Sound.loudness(profile, enabled: settings.enabled)
        onEngine { $0.stepAside(loudness: loudness) }
    }

    /// Reads the audio thread's counters once a second, logs anything abnormal, latches faults.
    private func logDiagnostics() {
        let d = engine.dsp
        let callbacks = d.callbacks, nans = d.nanEvents, limited = d.limitedSamples, short = d.shortBuffers
        d.callbacks = 0; d.nanEvents = 0; d.limitedSamples = 0; d.shortBuffers = 0
        let dropped = d.droppedBlocks
        d.droppedBlocks = 0
        // A route can start without its IOProc ever firing (seen after coreaudiod stalls): that is silence too.
        // While no app plays, Core Audio doesn't run the route at all; that is rest, not a stall.
        if engine.hears(apps.flatMap(\.processes)) { playedAt = uptime } else { restedAt = uptime }
        // Both swaps happen in silence.
        if engine.isRunning, uptime - routeStartedAt > 10, uptime - playedAt > 1, engine.isWaiting ? !shouldRest : shouldRest && callbacks > 0 {
            Log.info(engine.isWaiting ? "someone is back; the route runs ahead of the sound" : "nothing plays; the route waits for sound")
            rebuild()
            return
        }
        // Judged by when the audio thread last ran, so a pause of this thread doesn't count against it. On the way to
        // sleep Core Audio stops it, and waking makes a new route.
        let quiet = uptime - max(d.lastCallback, routeStartedAt, restedAt)
        if engine.isRunning, quiet > 2, uptime - sleepAskedAt > 30 {
            Log.warn("audio thread stalled: no callback for \(String(format: "%.1f", quiet)) s")
            dropStalledRoute()
            return
        }
        if d.heardSignal, !signalLogged { Log.info("signal reaches the output"); signalLogged = true }
        if engine.isRunning, callbacks > 0 {
            if retry.failures > 0 { retry = RouteRetry() }
            Watchdog.raiseOutput()
        }
        if dropped > 0 { Log.warn("left out \(dropped) blocks of an app that sent broken audio") }
        if faulted, let last = recentFaults.last, Date().timeIntervalSince(last) > 10 {
            Log.info("trying again after a fault")
            faulted = false
            error = standingProblem
            d.requestRestart()
            return
        }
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
            error = standingProblem
            Log.error("FAULT: \(nans) non-finite samples, \(recentFaults.count) glitches in a minute; output latched silent until restart")
        }
    }

    private func refreshOutputs() {
        let found = CA.outputDevices.map { OutputDevice(id: $0, name: CA.getString($0, kAudioObjectPropertyName) ?? "Output") }
        guard found != outputs else { return }
        outputs = found
        // What came or went may be what kept the output from playing.
        if retry.gaveUp { recover("outputs changed") }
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
                ?? Self.webKitOwner(of: proc)
                ?? running.first { $0.processIdentifier == proc.pid }
            let key = owner?.bundleIdentifier ?? (proc.bundleID.isEmpty ? "pid:\(proc.pid)" : proc.bundleID)
            var entry = groups[key] ?? (owner, [], false, false)
            entry.procs.append(proc.object)
            learnHelper(proc.bundleID, of: key)
            entry.playing = entry.playing || proc.isRunningOutput
            entry.recording = entry.recording || proc.isRunningInput
            groups[key] = entry
        }
        let found: [AudioApp] = groups.compactMap { key, g in
            guard g.playing || settings.apps[key] != nil else { return nil }
            let fallbackName = Self.processName(g.procs.first) ?? key.split(separator: ".").last.map(String.init) ?? key
            let known = Self.systemNames[key]
            return AudioApp(key: key, name: known?.name ?? g.app?.localizedName ?? fallbackName,
                            icon: known.map { NSWorkspace.shared.icon(forFile: "/System/Applications/\($0.icon).app") } ?? g.app?.icon ?? Self.bundleIcon(g.procs.first),
                            processes: g.procs, isPlaying: g.playing, isCall: g.playing && g.recording)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        guard found != apps else { return }
        let calls = apps.filter(\.isCall).map(\.key)
        apps = found
        if case .app(let key) = expanded, !found.contains(where: { $0.key == key }) { expanded = nil }
        if found.filter(\.isCall).map(\.key) != calls { push() }
    }

    /// Parts of macOS that play sound without being an app, and the app whose icon stands for them.
    private static let systemNames = ["com.apple.TelephonyUtilities": (name: "Calls", icon: "FaceTime"),
                                      "systemsoundserverd": (name: "System sounds", icon: "System Settings")]

    private static let responsiblePID = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: (@convention(c) (pid_t) -> pid_t).self) }

    /// Safari and every other WebKit app play through a helper of Apple's that carries no trace of them but this.
    private static func webKitOwner(of proc: AudioProcess) -> NSRunningApplication? {
        guard proc.bundleID.hasPrefix("com.apple.WebKit."), let pid = responsiblePID?(proc.pid), pid > 0, pid != proc.pid,
              let app = NSRunningApplication(processIdentifier: pid), app.bundleIdentifier != nil else { return nil }
        return app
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
        if isLive { Watchdog.markCleanExit(); microphone.leave() }
        // coreaudiod can hold the queue for over a minute. Ending without it is safe: macOS removes the taps.
        let done = DispatchSemaphore(value: 0)
        engineQueue.async { [engine] in engine.stop(); done.signal() }
        Log.info(done.wait(timeout: .now() + 2) == .success ? "stopped; goodbye" : "coreaudiod is busy; quitting without it")
        Log.flush()
    }
}
