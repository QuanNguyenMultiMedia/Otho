import Foundation

/// Everything one tap needs: its app's volume and EQ, and whether that app is in a call.
public struct StripSettings: Sendable, Equatable {
    public var gain: Float
    public var bands: [Band]
    public var isCall: Bool
    public init(gain: Float = 1, bands: [Band] = [], isCall: Bool = false) {
        self.gain = gain
        self.bands = bands
        self.isCall = isCall
    }
}

/// The output stage shared by every app.
public struct MasterSettings: Sendable, Equatable {
    public var bands: [Band]
    public var preamp: Double
    public var volume: Float
    public var stage: StageSettings
    /// Bring every strip to the same loudness.
    public var levels: Bool
    /// Turn the other strips down while a call is audible.
    public var ducks: Bool
    public init(bands: [Band] = [], preamp: Double = 0, volume: Float = 1, stage: StageSettings = .init(), levels: Bool = false, ducks: Bool = false) {
        self.bands = bands
        self.preamp = preamp
        self.volume = volume
        self.stage = stage
        self.levels = levels
        self.ducks = ducks
    }
}

/// Renders one route: strips (EQ, loudness, volume, ducking) → mix → output EQ → stage → limiter → fade.
/// The render path never allocates or blocks. Settings are plain aligned words or staged in `FilterBank`.
public final class DSP: @unchecked Sendable {
    public static let maxFrames = 16384
    public static let maxOutputBands = 3 * Preset.maxBands
    static let loudnessTarget = -16.0
    static let levelRange = -12.0...9.0
    static let callGate = -45.0
    static let duckGain: Float = 0.25

    private final class Strip {
        let eq: FilterBank
        var loudness: Loudness
        var gain: Float = 1
        var isCall = false
        var smoothGain: Float = 0
        var levelGain: Float = 1
        init(sampleRate: Double) {
            eq = FilterBank(capacity: Preset.maxBands, sampleRate: sampleRate)
            loudness = Loudness(sampleRate: sampleRate)
        }
    }

    public let sampleRate: Double
    private let strips: [Strip]
    private let eq: FilterBank
    private var limiter: Limiter
    private var stage: Stage
    private let mixBuffer: UnsafeMutablePointer<Float>
    private let stripBuffer: UnsafeMutablePointer<Float>
    /// Interleaved stereo result of the last block.
    public var output: UnsafePointer<Float> { UnsafePointer(mixBuffer) }
    public let spectrum: SpectrumTap

    private var preampGain: Float = 1
    private var volume: Float = 1
    private var levels = false
    private var ducks = false
    private var outGain: Float = 0
    private var duck: Float = 1
    private var duckHold = 0
    private let smoothing: Float

    /// 1 while running, 0 to fade out before the route is torn down. Every level change ramps over ~30 ms.
    public var fadeTarget: Float = 1
    public private(set) var level: Float = 0

    // Diagnostics written by the audio thread, read and reset by the main thread once a second.
    public var callbacks = 0
    public var limitedSamples = 0
    public var shortBuffers = 0
    public var nanEvents = 0
    /// Blocks left out of the mix because one app's sound turned NaN or infinite.
    public var droppedBlocks = 0
    /// `ProcessInfo.systemUptime` of the last callback, or 0. It stands still while the Mac sleeps.
    public private(set) var lastCallback: TimeInterval = 0
    /// The longest any callback took, in seconds.
    public var slowestRender: TimeInterval = 0
    public private(set) var heardSignal = false
    /// Latched when the signal turns NaN or infinite; silent until `requestRestart`.
    public private(set) var faulted = false
    private var restartRequested = false

    public init(sampleRate: Double, strips count: Int) {
        self.sampleRate = sampleRate
        strips = (0..<max(count, 1)).map { _ in Strip(sampleRate: sampleRate) }
        eq = FilterBank(capacity: Self.maxOutputBands, sampleRate: sampleRate)
        limiter = Limiter(sampleRate: sampleRate)
        stage = Stage(sampleRate: sampleRate)
        spectrum = SpectrumTap()
        mixBuffer = .allocate(capacity: Self.maxFrames * 2)
        stripBuffer = .allocate(capacity: Self.maxFrames * 2)
        mixBuffer.initialize(repeating: 0, count: Self.maxFrames * 2)
        stripBuffer.initialize(repeating: 0, count: Self.maxFrames * 2)
        smoothing = Float(1 - exp(-1 / (0.03 * sampleRate)))
        _ = Self.secondsPerTick  // worked out here, not on the audio thread
    }

    deinit { limiter.deallocate(); mixBuffer.deallocate(); stripBuffer.deallocate() }

    // MARK: Control side

    public func set(_ s: StripSettings, strip i: Int) {
        guard strips.indices.contains(i) else { return }
        strips[i].gain = s.gain
        strips[i].isCall = s.isCall
        strips[i].eq.set(s.bands)
    }

    public func set(_ m: MasterSettings) {
        eq.set(m.bands)
        preampGain = Float(pow(10, m.preamp / 20))
        volume = m.volume
        stage.settings = m.stage
        levels = m.levels
        ducks = m.ducks
    }

    /// Before the first render: filters start at their settings instead of gliding from flat.
    public func prepare() {
        eq.snap()
        strips.forEach { $0.eq.snap() }
    }

    public func history(strip i: Int) -> LoudnessHistory { strips[i].loudness.history }

    /// Before the first render.
    public func seed(_ history: LoudnessHistory, strip i: Int) {
        strips[i].loudness.history = history
        strips[i].levelGain = Self.levelGain(history)
    }

    /// Clears a fault: clean filter memory and a ramp in from silence, done by the audio thread.
    public func requestRestart() { restartRequested = true }

    // MARK: Audio thread

    private var beganAt: TimeInterval = 0
    private static let secondsPerTick: Double = {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return Double(base.numer) / Double(base.denom) / 1e9
    }()
    private static func uptime() -> TimeInterval { Double(mach_absolute_time()) * secondsPerTick }

    private static func isFinite(_ x: UnsafePointer<Float>, frames: Int) -> Bool {
        var sum: Float = 0
        for i in 0..<frames * 2 { sum += x[i] * 0 }
        return sum == 0
    }

    public func begin(frames: Int) {
        callbacks += 1
        beganAt = Self.uptime()
        lastCallback = beganAt
        if restartRequested {
            restartRequested = false
            eq.snap()
            for s in strips { s.eq.snap(); s.loudness.reset(); s.smoothGain = 0; s.levelGain = 1 }
            limiter.reset()
            stage.reset()
            level = 0; outGain = 0; duck = 1; duckHold = 0
            faulted = false
        }
        mixBuffer.update(repeating: 0, count: frames * 2)
        updateDuck(frames: frames)
    }

    static func levelGain(_ h: LoudnessHistory) -> Float {
        guard h.heard > 0.4 else { return 1 }
        let db = min(max(loudnessTarget - h.lufs, levelRange.lowerBound), levelRange.upperBound)
        return Float(pow(10, db / 20))
    }

    private func updateDuck(frames: Int) {
        var calling = false
        if ducks { for s in strips where s.isCall && s.gain > 0 && s.loudness.momentary > Self.callGate { calling = true } }
        duckHold = calling ? Int(0.6 * sampleRate) : max(duckHold - frames, 0)
        let target: Float = duckHold > 0 && ducks ? Self.duckGain : 1
        duckStep = (target, Float(1 - exp(-1 / ((target < duck ? 0.08 : 0.5) * sampleRate))))
        duckStart = duck
    }
    private var duckStep: (target: Float, k: Float) = (1, 0)
    private var duckStart: Float = 1

    /// Adds one tap's audio to the mix.
    public func add(strip t: Int, _ data: UnsafePointer<Float>, channels ch: Int, frames n: Int) {
        guard t < strips.count else { return }
        let s = strips[t], x = stripBuffer, right = ch > 1 ? 1 : 0
        for i in 0..<n { x[2 * i] = data[i * ch]; x[2 * i + 1] = data[i * ch + right] }
        s.eq.process(x, frames: n)
        // One app's broken sound is left out; the others play on.
        guard Self.isFinite(x, frames: n) else {
            droppedBlocks += 1
            s.eq.snap(); s.loudness.reset(); s.smoothGain = 0; s.levelGain = 1
            return
        }
        s.loudness.measure(x, frames: n)
        let levelTarget = levels ? Self.levelGain(s.loudness.history) : 1
        let levelK = Float(1 - exp(-1 / (0.4 * sampleRate)))
        let k = smoothing, gain = s.gain, ducked = !s.isCall
        var g = s.smoothGain, lv = s.levelGain, d = duckStart
        for i in 0..<n {
            g += (gain - g) * k
            lv += (levelTarget - lv) * levelK
            d += (duckStep.target - d) * duckStep.k
            let total = g * lv * (ducked ? d : 1)
            mixBuffer[2 * i] += x[2 * i] * total
            mixBuffer[2 * i + 1] += x[2 * i + 1] * total
        }
        s.smoothGain = g; s.levelGain = lv
    }

    public func finish(frames: Int) {
        let x = mixBuffer, k = smoothing
        for _ in 0..<frames { duck += (duckStep.target - duck) * duckStep.k }
        let target = preampGain * volume
        for i in 0..<frames {
            outGain += (target - outGain) * k
            x[2 * i] *= outGain; x[2 * i + 1] *= outGain
        }
        eq.process(x, frames: frames)
        // A filter that blew up must never reach the ears, and must not poison the limiter's memory.
        if !faulted, !Self.isFinite(x, frames: frames) { nanEvents += 1; faulted = true }
        if faulted { x.update(repeating: 0, count: frames * 2); return }
        stage.process(x, frames: frames)
        limitedSamples += limiter.process(x, frames: frames)
        for i in 0..<frames {
            level += (fadeTarget - level) * k
            x[2 * i] *= level; x[2 * i + 1] *= level
        }
        if !heardSignal, frames > 0, x[0] != 0 { heardSignal = true }
        spectrum.write(x, frames: frames)
        slowestRender = max(slowestRender, Self.uptime() - beganAt)
    }
}
