import Foundation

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

    public init() {}

    /// Fields missing from an older version take their defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        levels = try c.decodeIfPresent(Bool.self, forKey: .levels) ?? false
        ducks = try c.decodeIfPresent(Bool.self, forKey: .ducks) ?? false
        outputs = try c.decodeIfPresent([String: OutputProfile].self, forKey: .outputs) ?? [:]
        apps = try c.decodeIfPresent([String: AppSettings].self, forKey: .apps) ?? [:]
        presets = try c.decodeIfPresent([Preset].self, forKey: .presets) ?? []
        shortcuts = try c.decodeIfPresent([ShortcutAction: Shortcut].self, forKey: .shortcuts) ?? [:]
        donationAsk = try c.decodeIfPresent(DonationAsk.self, forKey: .donationAsk) ?? DonationAsk()
    }

    private static let key = "settings"

    /// - Parameter currentOutput: receives the sound of Tonal 1.0, which had one curve for every output.
    public static func load(from defaults: UserDefaults, currentOutput: String) -> SavedState {
        if let data = defaults.data(forKey: key), let s = try? JSONDecoder().decode(SavedState.self, from: data) { return s }
        var s = SavedState()
        let decoder = JSONDecoder()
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

    public func save(to defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}
