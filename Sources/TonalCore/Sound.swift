import Foundation

/// How one output device sounds.
public struct OutputProfile: Codable, Hashable, Sendable {
    public var tone: Preset
    /// The sound shaped by hand for this output, kept here while another one is on.
    var setAside: Preset?
    /// Measured correction for the headphones on this output.
    public var correction: Preset?
    /// Result of the listening test on this output.
    public var personal: [Band]?
    public var volume: Double
    public var stage = StageSettings()

    public init(tone: Preset = .flat, correction: Preset? = nil, personal: [Band]? = nil, volume: Double = 1) {
        self.tone = tone
        self.correction = correction
        self.personal = personal
        self.volume = volume
    }

    /// Profiles saved before 1.2 have no stage.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tone = try c.decode(Preset.self, forKey: .tone)
        setAside = try? c.decodeIfPresent(Preset.self, forKey: .setAside)
        correction = try c.decodeIfPresent(Preset.self, forKey: .correction)
        personal = try c.decodeIfPresent([Band].self, forKey: .personal)
        volume = try c.decode(Double.self, forKey: .volume)
        stage = try c.decodeIfPresent(StageSettings.self, forKey: .stage) ?? StageSettings()
    }

    /// What a sound is called once it was shaped by hand. No preset can take this name.
    public static let customName = "Custom"

    /// This output's own sound, whether or not it is on.
    public var custom: Preset? { tone.name == Self.customName ? tone : setAside }

    /// The curve was changed: from now on it is this output's own.
    public mutating func shape(_ changed: Preset) {
        guard !changed.sameSound(as: tone) else { return }
        tone = changed
        tone.name = Self.customName
        setAside = nil
    }

    /// Another sound goes on. The output's own is kept.
    public mutating func pick(_ sound: Preset) {
        setAside = sound.name == Self.customName ? nil : custom
        tone = sound
    }

    /// Back to the sounds of an earlier moment.
    public mutating func takeSound(of past: OutputProfile) {
        tone = past.tone
        setAside = past.setAside
    }

    /// Before 1.5 a changed sound kept the name it started from.
    public mutating func nameChangedSound(among presets: [Preset]) {
        guard custom == nil, presets.last(where: { $0.name == tone.name })?.sameSound(as: tone) != true else { return }
        tone.name = Self.customName
    }

    /// Everything under the tone curve.
    public var foundation: [Band] { (correction?.bands ?? []) + (personal ?? []) }
}

public struct AppSettings: Codable, Hashable, Sendable {
    public var volume: Double
    public var tone: Preset?
    public init(volume: Double = 1, tone: Preset? = nil) {
        self.volume = volume
        self.tone = tone
    }
    public var isDefault: Bool { volume == 1 && tone == nil }
}

/// What the output stage plays right now.
public enum Listening: Equatable, Sendable {
    case normal
    /// The untouched sound, as loud as the equalized one.
    case original
    case tasting(TasteTest, TasteTest.Side)
}

public enum Sound {
    /// How loud a profile plays next to the untouched sound (1 is equal).
    public static func loudness(_ p: OutputProfile, enabled: Bool) -> Double {
        let full = p.foundation + p.tone.bands
        return p.volume * (enabled ? pow(10, (Curve.preamp(full) + Curve.loudness(full)) / 20) : 1)
    }

    public static func output(_ p: OutputProfile, enabled: Bool, listening: Listening) -> (bands: [Band], preamp: Double) {
        let full = p.foundation + p.tone.bands
        switch listening {
        case .normal:
            return enabled ? (full, Curve.preamp(full)) : ([], 0)
        case .original:
            return ([], enabled ? Curve.preamp(full) + Curve.loudness(full) : 0)
        case .tasting(let test, let side):
            // Both sides play equally loud, so neither wins by volume.
            let base = (p.correction?.bands ?? []) + p.tone.bands
            let mine = base + test.bands(side), other = base + test.bands(side.other)
            let shared = min(Curve.preamp(mine) + Curve.loudness(mine), Curve.preamp(other) + Curve.loudness(other))
            return (mine, shared - Curve.loudness(mine))
        }
    }
}
