import Foundation

/// How Otho Microphone sounds, and which microphone it takes its sound from.
public struct MicrophoneSettings: Codable, Equatable, Sendable {
    /// By UID. Without one, or while it is unplugged, the Mac's own choice.
    public var device: String?
    /// Take out what the speakers play.
    public var removesSpeakers = true
    /// Take out noise and the room's echo.
    public var isolates = true
    public var levels = true
    public var tone = Preset.flat

    public init() {}
}

/// Everything Tonal remembers.
public struct SavedState: Codable, Equatable, Sendable {
    public var enabled = true
    public var levels = false
    public var ducks = false
    /// By device UID.
    public var outputs: [String: OutputProfile] = [:]
    /// By bundle ID; apps at their defaults are left out.
    public var apps: [String: AppSettings] = [:]
    public var presets: [Preset] = []
    public var shortcuts: [ShortcutAction: Shortcut] = [:]
    public var donationAsk = DonationAsk()
    public var microphone = MicrophoneSettings()
    /// The first screens are done. Whoever has settings from before them needs none.
    public var isWelcomed = false

    public init() {}

    /// Fields missing from an older version take their defaults. One that can't be read is left out, so it never costs
    /// the rest: losing everything would also lose the volume.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            guard c.contains(key) else { return nil }
            let value = try? c.decode(type, forKey: key)
            if value == nil { (decoder.userInfo[Losses.key] as? Losses)?.count += 1 }
            return value
        }
        func readAll<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> [String: T] {
            (read([String: Readable<T>].self, key) ?? [:]).compactMapValues(\.value)
        }
        enabled = read(Bool.self, .enabled) ?? true
        levels = read(Bool.self, .levels) ?? false
        ducks = read(Bool.self, .ducks) ?? false
        outputs = readAll(OutputProfile.self, .outputs).mapValues(\.inRange)
        apps = readAll(AppSettings.self, .apps).mapValues(\.inRange)
        presets = (read([Readable<Preset>].self, .presets) ?? []).compactMap(\.value).map(\.inRange)
        shortcuts = Dictionary(uniqueKeysWithValues: readAll(Shortcut.self, .shortcuts).compactMap { name, s in
            ShortcutAction(rawValue: name).map { ($0, s) }
        })
        donationAsk = read(DonationAsk.self, .donationAsk) ?? DonationAsk()
        microphone = read(MicrophoneSettings.self, .microphone) ?? MicrophoneSettings()
        microphone.tone = microphone.tone.inRange
        isWelcomed = read(Bool.self, .isWelcomed) ?? true
    }

    private static let key = "settings"
    /// Settings that couldn't be read in full, kept as they were.
    static let rejectedKey = "settings.rejected"

    /// - Parameter currentOutput: receives the sound of Tonal 1.0, which had one curve for every output.
    public static func load(from defaults: UserDefaults, currentOutput: String) -> SavedState {
        let decoder = JSONDecoder(), losses = Losses()
        decoder.userInfo[Losses.key] = losses
        if let data = defaults.data(forKey: key) {
            let s = try? decoder.decode(SavedState.self, from: data)
            if s == nil || losses.count > 0 { defaults.set(data, forKey: rejectedKey) }
            if let s { return s }
        }
        var s = SavedState()
        s.enabled = defaults.object(forKey: "enabled") as? Bool ?? true
        s.apps = (defaults.dictionary(forKey: "appVolumes") as? [String: Double] ?? [:]).mapValues { AppSettings(volume: $0) }
        s.presets = defaults.data(forKey: "userPresets").flatMap { try? decoder.decode([Preset].self, from: $0) } ?? []
        var profile = OutputProfile(volume: defaults.object(forKey: "master") as? Double ?? 1)
        if var tone = defaults.data(forKey: "preset").flatMap({ try? decoder.decode(Preset.self, from: $0) }) {
            // An untouched built-in takes its new, dip-free shape.
            let edited = tone.name.hasSuffix(" •")
            if edited { tone.name.removeLast(2) }
            profile.tone = edited ? tone : Preset.builtIn.first { $0.name == tone.name } ?? tone
        }
        if !currentOutput.isEmpty { s.outputs[currentOutput] = profile }
        return s
    }

    /// Settings from before 1.5, where a changed sound had no name of its own and a preset could be called anything.
    public mutating func nameCustomSounds() {
        if let i = presets.firstIndex(where: { $0.name == OutputProfile.customName }) {
            presets[i].name = Preset.freeName(OutputProfile.customName, among: presets.map(\.name))
        }
        let known = Preset.builtIn + presets
        outputs = outputs.mapValues { var p = $0; p.nameChangedSound(among: known); return p }
    }

    /// Keeps the last good settings when these can't be written.
    public func save(to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
    }
}

/// Counts what `SavedState` had to leave out.
private final class Losses: @unchecked Sendable {
    static let key = CodingUserInfoKey(rawValue: "losses")!
    var count = 0
}

/// An entry of a list or dictionary that is nil, and counted, when it can't be read.
private struct Readable<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
        if value == nil { (decoder.userInfo[Losses.key] as? Losses)?.count += 1 }
    }
}

private extension Double {
    func within(_ range: ClosedRange<Double>) -> Double { min(max(self, range.lowerBound), range.upperBound) }
}

private extension Band {
    var inRange: Band {
        var b = self
        b.frequency = frequency.within(1...96000)
        b.gain = gain.within(-Preset.gainLimit...Preset.gainLimit)
        b.q = q.within(0.05...100)
        return b
    }
}

private extension Preset {
    var inRange: Preset { Preset(name: name, bands: bands.map(\.inRange)) }
}

private extension OutputProfile {
    var inRange: OutputProfile {
        var p = self
        p.tone = tone.inRange
        p.setAside = setAside?.inRange
        p.correction = correction?.inRange
        p.personal = personal?.map(\.inRange)
        p.volume = volume.within(0...2)
        p.stage.balance = stage.balance.within(-1...1)
        return p
    }
}

private extension AppSettings {
    var inRange: AppSettings { AppSettings(volume: volume.within(0...2), tone: tone?.inRange) }
}
