import AVFoundation
import CoreAudio
import MicCore
import TonalCore

struct InputDevice: Identifiable, Equatable {
    let id: AudioObjectID
    let uid: String
    let name: String
    let isVirtual: Bool
}

/// Otho Microphone: whether it is on this Mac, what it listens to, and the voice in it while an app uses it.
/// Whenever Otho can't give a voice it takes the microphone away, and apps move to the Mac's own input.
@MainActor
final class Microphone: ObservableObject {
    @Published private(set) var isInstalled = false
    @Published private(set) var isOutdated = false
    /// Apps can pick it.
    @Published private(set) var isOn = false
    /// Being added or removed.
    @Published private(set) var isChanging = false
    @Published private(set) var devices: [InputDevice] = []
    /// What it listens to: the chosen microphone, or the one that stands in for it.
    @Published private(set) var source: InputDevice?
    @Published private(set) var problem: Problem?
    /// The voice, for the panel, while an app listens.
    @Published private(set) var live: DSP?

    private let speakers: SpeakerSound
    private var settings = MicrophoneSettings()
    private let life = LifeSign()
    private var feed: AudioObjectID?, knownFeed: AudioObjectID?, microphone: AudioObjectID?
    private var stopListening: (() -> Void)?
    /// Core Audio blocks for as long as a microphone takes to open.
    private let queue = DispatchQueue(label: "tonal.microphone", qos: .userInitiated)
    private var engine: MicEngine?
    private var isStarting = false
    private var lastBuffers = (heard: 0, played: 0), stuck = 0
    /// Counts up to bring the microphone back after a failure; see the driver. It starts from the clock, as the driver
    /// still knows the number of an Otho that crashed.
    private var number = Int32(truncatingIfNeeded: Int(Date().timeIntervalSinceReferenceDate))
    /// Since when the driver has been signed to and shows no microphone.
    private var missingSince: Date?
    /// The Mac's own choice, remembered for when that is Otho Microphone itself.
    private var usualUID: String?
    private var retry = RouteRetry(), retryAt = Date.distantPast, startedAt = Date.distantPast

    init(speakers: SpeakerSound) { self.speakers = speakers }

    #if DEBUG
    /// For pictures.
    func pose(isInstalled: Bool, devices: [InputDevice] = [], problem: Problem? = nil) {
        self.isInstalled = isInstalled
        self.devices = devices
        source = devices.first
        self.problem = problem
        isOn = isInstalled && problem == nil
    }
    #endif

    func apply(_ new: MicrophoneSettings) {
        guard new != settings else { return }
        let moved = new.device != settings.device
        settings = new
        engine?.chain.set(new)
        if moved { resetRetry(); check() }
    }

    // MARK: Adding and removing

    func install() { change("install", MicDriver.install) }
    func remove() { change("removal", MicDriver.remove) }

    private func change(_ name: String, _ work: @escaping () async throws -> Void) {
        guard !isChanging else { return }
        isChanging = true
        problem = nil
        stop()
        Task {
            do {
                try await work()
                Log.info("microphone \(name) done")
                resetRetry()
                // The audio server takes a moment to come back.
                for _ in 0..<20 where (MicDriver.feed != nil) != (name == "install") { try? await Task.sleep(for: .milliseconds(500)) }
                failure = name == "install" && MicDriver.feed == nil ? Self.notLoaded : nil
            } catch MicDriver.Failure.cancelled {
                failure = nil
            } catch {
                Log.error("microphone \(name) failed: \(error)")
                failure = name == "install" ? "Otho Microphone could not be added. Try again." : "Otho Microphone could not be removed. Try again."
            }
            isChanging = false
            check()
        }
    }
    private var failure: Problem?
    private static let notLoaded: Problem = "macOS didn't load Otho Microphone. Restart your Mac to finish."

    private var hasAsked = false
    private func ask() {
        hasAsked = true
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in DispatchQueue.main.async { self?.check() } }
    }

    // MARK: Once a second, and when something changes

    func check() {
        guard !isChanging else { return }
        feed = MicDriver.feed
        update(\.isInstalled, feed != nil)
        if feed != knownFeed { knownFeed = feed; update(\.isOutdated, feed != nil && MicDriver.isOutdated) }
        if feed != nil, failure == Self.notLoaded { failure = nil }
        refreshDevices()
        let allowed = AVCaptureDevice.authorizationStatus(for: .audio)
        if feed != nil, allowed == .notDetermined, !hasAsked { ask() }
        if feed == nil { update(\.problem, failure) }
        else if allowed == .denied || allowed == .restricted { update(\.problem, Problem("Allow Otho to use the microphone.", page: .microphone)) }
        else if source == nil { update(\.problem, "Connect a microphone.") }
        else if retry.gaveUp { update(\.problem, "\(source?.name ?? "The microphone") doesn't start. Choose another one.") }
        else { update(\.problem, failure) }

        let canListen = feed != nil && allowed == .authorized && source != nil && !retry.gaveUp && Date() >= retryAt
        update(\.isOn, canListen)
        life.set(canListen ? number : 0, feed: feed)
        followListeners()
        guard canListen, let feed, let source else { missingSince = nil; stop(); return }
        guard isShown(), isWell() else { return }
        let isHeard = microphone.map { CA.get($0, kAudioDevicePropertyDeviceIsRunningSomewhere, default: UInt32(0)) != 0 } ?? false
        if !isHeard { stop() } else if let engine {
            let rate = CA.get(source.id, kAudioDevicePropertyNominalSampleRate, default: Float64(0))
            if engine.source != source.id || (rate > 0 && rate != engine.rate) { start(source, feed) }
        } else { start(source, feed) }
    }

    /// Tells the driver at once; apps then use the Mac's own input.
    func leave() { life.leave() }

    /// The audio server is gone, and every device id with it.
    func forget() {
        engine = nil
        speakers.isWanted = false
        knownFeed = nil
        live = nil
        stopListening = nil
        microphone = nil
        missingSince = nil
        life.set(0, feed: nil)
    }

    private func update<T: Equatable>(_ path: ReferenceWritableKeyPath<Microphone, T>, _ value: T) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    private func refreshDevices() {
        let found = CA.inputDevices.map { id in
            InputDevice(id: id, uid: CA.getString(id, kAudioDevicePropertyDeviceUID) ?? "", name: CA.getString(id, kAudioObjectPropertyName) ?? "Microphone",
                        isVirtual: CA.get(id, kAudioDevicePropertyTransportType, default: UInt32(0)) == kAudioDeviceTransportTypeVirtual)
        }
        update(\.devices, found)
        let usual = CA.get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, default: AudioObjectID(0))
        // An app's virtual device is silent unless somebody means it.
        if let now = found.first(where: { $0.id == usual && !$0.isVirtual }) { usualUID = now.uid }
        let old = source
        update(\.source, found.first { $0.uid == settings.device } ?? found.first { $0.uid == usualUID } ?? found.first { !$0.isVirtual })
        if source?.uid != old?.uid { resetRetry() }
    }

    /// Told as soon as an app opens or closes Otho Microphone, which has a new id each time it comes back.
    private func followListeners() {
        let now = MicDriver.microphone
        guard now != microphone else { return }
        stopListening?()
        microphone = now
        stopListening = now.map { CA.listen($0, kAudioDevicePropertyDeviceIsRunningSomewhere) { [weak self] in MainActor.assumeIsolated { self?.check() } } }
    }

    // MARK: The voice

    /// The one that listens now goes on until the new microphone is open: a longer silence and the driver ends the call's sound.
    private func start(_ source: InputDevice, _ feed: AudioObjectID) {
        guard !isStarting else { return }
        isStarting = true
        let settings = settings, speakers = speakers, old = engine
        queue.async { [weak self] in
            var made = MicEngine(source: source.id, feed: feed, speakers: speakers, settings: settings)
            old?.stop()
            if made?.play() == false { made = nil }
            DispatchQueue.main.async { [made] in
                guard let self else { made?.stop(); return }
                self.isStarting = false
                guard let made else { self.stop(); self.failed("'\(source.name)' did not start"); return }
                Log.info("microphone: listening to '\(source.name)' at \(made.rate)")
                self.engine = made
                self.live = made.chain.dsp
                self.lastBuffers = (0, 0); self.stuck = 0; self.startedAt = Date()
                made.chain.set(self.settings)  // whatever changed meanwhile
                self.check()
            }
        }
    }

    private func stop() {
        guard let old = engine else { return }
        engine = nil
        live = nil
        speakers.isWanted = false
        Log.info("microphone: off")
        queue.async { old.stop() }
    }

    /// The driver takes the microphone away by itself when Otho's sound stops, and waits for a new number.
    private func isShown() -> Bool {
        guard microphone == nil else { missingSince = nil; return true }
        let since = missingSince ?? Date()
        missingSince = since
        guard Date().timeIntervalSince(since) > 3 else { return true }
        missingSince = nil
        stop()
        failed("the driver took it away")
        return false
    }

    /// A microphone that stopped sending is as dead as one that never started.
    private func isWell() -> Bool {
        guard let engine else { return true }
        let now = engine.buffers
        if engine.chain.faults > 0 { Log.warn("microphone: \(engine.chain.faults) blocks went through plain after a fault"); engine.chain.faults = 0 }
        // `check` also runs between seconds.
        guard Date().timeIntervalSince(watchedAt) > 0.9 else { return true }
        watchedAt = Date()
        stuck = now.heard == lastBuffers.heard || now.played == lastBuffers.played ? stuck + 1 : 0
        lastBuffers = now
        if stuck >= 3 { stop(); failed("no sound for 3 s"); return false }
        if retry.failures > 0, Date().timeIntervalSince(startedAt) > 10 { resetRetry() }
        return true
    }
    private var watchedAt = Date.distantPast

    private func failed(_ reason: String) {
        retry.failed()
        retryAt = Date().addingTimeInterval(retry.delay)
        number += 1
        Log.warn("microphone: \(reason); apps use the Mac's input, trying again in \(Int(retry.delay)) s")
        check()
    }

    private func resetRetry() { retry = RouteRetry(); retryAt = .distantPast }
}
