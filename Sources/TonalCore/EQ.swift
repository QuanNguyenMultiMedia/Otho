import Foundation

public enum FilterKind: String, Codable, CaseIterable, Sendable {
    case peak = "PK", lowShelf = "LSC", highShelf = "HSC", lowCut = "HP", highCut = "LP", notch = "NO"

    /// Cuts and notches have a fixed depth; their Q sets the shape.
    public var hasGain: Bool { self == .peak || self == .lowShelf || self == .highShelf }
}

public enum Channel: String, Codable, CaseIterable, Sendable {
    case both, left, right
}

public struct Band: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var kind: FilterKind
    public var frequency: Double
    public var gain: Double
    public var q: Double
    public var channel = Channel.both

    public init(kind: FilterKind, frequency: Double, gain: Double, q: Double, channel: Channel = .both) {
        self.kind = kind
        self.frequency = frequency
        self.gain = gain
        self.q = q
        self.channel = channel
    }

    /// Bands saved before 1.2 have no channel.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(FilterKind.self, forKey: .kind)
        frequency = try c.decode(Double.self, forKey: .frequency)
        gain = try c.decode(Double.self, forKey: .gain)
        q = try c.decode(Double.self, forKey: .q)
        channel = try c.decodeIfPresent(Channel.self, forKey: .channel) ?? .both
    }

    func sameSound(as other: Band) -> Bool {
        var o = other
        o.id = id
        return self == o
    }
}

public struct Preset: Codable, Hashable, Identifiable, Sendable {
    public static let maxBands = 32
    public static let gainLimit = 24.0

    public var id: String { name }
    public var name: String
    public var bands: [Band]

    public init(name: String, bands: [Band]) {
        self.name = name
        self.bands = bands
    }

    static let graphicFrequencies: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    /// Neighbouring bands overlap, so the band gains are solved until the summed curve passes through `targets`.
    static func graphic(_ name: String, _ targets: [Double]) -> Preset {
        var bands = graphicFrequencies.enumerated().map { i, f in
            Band(kind: i == 0 ? .lowShelf : i == 9 ? .highShelf : .peak, frequency: f, gain: 0, q: i == 0 || i == 9 ? 0.7 : 1)
        }
        for _ in 0..<40 {
            for i in bands.indices { bands[i] = Curve.fit(band: i, in: bands, to: targets[i]) }
        }
        for i in bands.indices { bands[i].gain = (bands[i].gain * 100).rounded() / 100 + 0 }
        return Preset(name: name, bands: bands)
    }

    public static let flat = graphic("Flat", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
    public static let builtIn: [Preset] = [
        flat,
        graphic("Bass", [6, 5, 3.5, 1.5, 0, 0, 0, 0, 0, 0]),
        graphic("Voice", [-4, -3, -1, 0, 1.5, 3, 3.5, 2.5, 0, -1]),
        graphic("Treble", [0, 0, 0, 0, 0, 0.5, 2, 3.5, 4.5, 5]),
        graphic("Loudness", [5, 3.5, 1, 0, -1, 0, 0, 1, 3, 4]),
        graphic("Night", [-6, -4, -2, 0, 1, 2, 2, 0, -2, -4]),
    ]

    /// This sound with its bands counted as those of `other` moved, one by one, so a screen can carry each over.
    public func following(_ other: Preset) -> Preset {
        var next = self
        var taken = Set<UUID>()
        for i in next.bands.indices {
            if i < other.bands.count { next.bands[i].id = other.bands[i].id }
            if !taken.insert(next.bands[i].id).inserted { next.bands[i].id = UUID() }
        }
        return next
    }

    /// `name`, or the first of "name 2", "name 3" and so on that no other sound has.
    public static func freeName(_ name: String, among taken: [String]) -> String {
        guard taken.contains(name) else { return name }
        var n = 2
        while taken.contains("\(name) \(n)") { n += 1 }
        return "\(name) \(n)"
    }

    public func sameSound(as other: Preset) -> Bool {
        bands.count == other.bands.count && zip(bands, other.bands).allSatisfy { $0.sameSound(as: $1) }
    }

    public var isFlat: Bool { bands.allSatisfy { $0.kind.hasGain && $0.gain == 0 } }

    /// Parses AutoEQ / Equalizer APO "ParametricEQ.txt". The file's preamp is ignored: Tonal derives its own.
    public static func parseAutoEQ(_ text: String, name: String) -> Preset? {
        var bands: [Band] = []
        var channel = Channel.both
        for raw in text.split(whereSeparator: \.isNewline) {
            let parts = raw.split(whereSeparator: \.isWhitespace).map(String.init)
            if parts.first == "Channel:" {
                let names = Set(parts.dropFirst().map { $0.uppercased() })
                channel = names == ["L"] ? .left : names == ["R"] ? .right : .both
                continue
            }
            guard parts.first?.hasPrefix("Filter") == true, parts.contains("ON") else { continue }
            func value(after key: String) -> Double? {
                guard let i = parts.firstIndex(of: key), i + 1 < parts.count,
                      let v = Double(parts[i + 1]), v.isFinite else { return nil }
                return v
            }
            let kind: FilterKind
            if parts.contains("LSC") || parts.contains("LS") { kind = .lowShelf }
            else if parts.contains("HSC") || parts.contains("HS") { kind = .highShelf }
            else if parts.contains("PK") || parts.contains("PEQ") { kind = .peak }
            else if parts.contains("HP") || parts.contains("HPQ") { kind = .lowCut }
            else if parts.contains("LP") || parts.contains("LPQ") { kind = .highCut }
            else if parts.contains("NO") { kind = .notch }
            else { continue }
            guard let fc = value(after: "Fc"), fc > 0, let gain = kind.hasGain ? value(after: "Gain") : 0 else { continue }
            bands.append(Band(kind: kind, frequency: fc, gain: min(max(gain, -gainLimit), gainLimit),
                              q: max(value(after: "Q") ?? 0.707, 0.05), channel: channel))
        }
        guard !bands.isEmpty else { return nil }
        return Preset(name: name, bands: Array(bands.prefix(maxBands)))
    }

    /// The same format, readable by AutoEQ-compatible apps and Equalizer APO.
    public var parametricText: String {
        var lines = [String(format: "Preamp: %.1f dB", Curve.preamp(bands))]
        var channel = Channel.both
        for (i, b) in bands.sorted(by: { $0.channel.order < $1.channel.order }).enumerated() {
            if b.channel != channel {
                channel = b.channel
                lines.append("Channel: \(channel == .left ? "L" : "R")")
            }
            let gain = b.kind.hasGain ? String(format: " Gain %.1f dB", b.gain) : ""
            let kind = b.kind.hasGain || b.kind == .notch ? b.kind.rawValue : b.kind.rawValue + "Q"
            lines.append("Filter \(i + 1): ON \(kind) Fc \(Int(b.frequency.rounded())) Hz\(gain)" + String(format: " Q %.2f", b.q))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

private extension Channel {
    var order: Int { self == .both ? 0 : self == .left ? 1 : 2 }
}

/// Questions about the summed response of a set of bands.
public enum Curve {
    public static let referenceRate = 48000.0
    /// 20 Hz – 20 kHz, evenly spaced in octaves.
    static let grid: [Double] = (0..<240).map { 20 * pow(1000, Double($0) / 239) }

    public static func response(_ bands: [Band], at f: Double, sampleRate: Double = referenceRate) -> Double {
        bands.reduce(0) { $0 + Biquad($1, sampleRate: sampleRate).response(at: f, sampleRate: sampleRate) }
    }

    /// The bands one ear hears. Asking for `.both` gives the left ear.
    public static func heard(_ bands: [Band], in channel: Channel) -> [Band] {
        let ear: Channel = channel == .right ? .right : .left
        return bands.filter { $0.channel == .both || $0.channel == ear }
    }

    public static func isSplit(_ bands: [Band]) -> Bool { bands.contains { $0.channel != .both } }

    /// Where a band's handle sits: on the curve its ear hears. A notch reaches minus infinity, so it shows the rest.
    public static func level(band i: Int, in bands: [Band]) -> Double {
        var all = bands
        if bands[i].kind == .notch { all.remove(at: i) }
        return response(heard(all, in: bands[i].channel), at: bands[i].frequency)
    }

    /// Band `i` changed so the summed curve passes through `target` dB at its frequency.
    public static func fit(band i: Int, in bands: [Band], to target: Double) -> Band {
        var others = bands
        var band = others.remove(at: i)
        let wanted = target - response(heard(others, in: band.channel), at: band.frequency)
        let limit = Preset.gainLimit
        switch band.kind {
        case .peak: band.gain = min(max(wanted, -limit), limit)
        // A shelf is halfway up its slope at its own frequency.
        case .lowShelf, .highShelf: band.gain = min(max(wanted * 2, -limit), limit)
        // A cut's level at its own frequency is its Q.
        case .lowCut, .highCut: band.q = min(max(pow(10, wanted / 20), 0.1), 10)
        case .notch: break
        }
        return band
    }

    /// Where a new band has the most room: 1 kHz on an empty curve, else the middle of the widest gap.
    public static func openFrequency(among bands: [Band]) -> Double {
        guard !bands.isEmpty else { return 1000 }
        let edges = [20] + bands.map { min(max($0.frequency, 20), 20000) }.sorted() + [20000]
        let widest = zip(edges, edges.dropFirst()).max { $0.1 / $0.0 < $1.1 / $1.0 }!
        return (widest.0 * widest.1).squareRoot().rounded()
    }

    /// Attenuation that keeps the loudest point of either ear's curve at or below 0 dB.
    public static func preamp(_ bands: [Band]) -> Double {
        let ears: [Channel] = isSplit(bands) ? [.left, .right] : [.left]
        let peak = ears.map { ear -> Double in
            let mine = heard(bands, in: ear)
            let filters = mine.map { Biquad($0, sampleRate: referenceRate) }
            return (grid + mine.map { min(max($0.frequency, 20), 20000) }).map { f in
                filters.reduce(0) { $0 + $1.response(at: f, sampleRate: referenceRate) }
            }.max() ?? 0
        }.max() ?? 0
        return -max(0, peak)
    }

    /// How much louder (dB, K-weighted) pink noise, a stand-in for music, gets through these bands.
    public static func loudness(_ bands: [Band]) -> Double {
        let k = Biquad.kWeighting(sampleRate: referenceRate)
        let ears: [Channel] = isSplit(bands) ? [.left, .right] : [.left]
        var before = 0.0, after = 0.0
        for ear in ears {
            let filters = heard(bands, in: ear).map { Biquad($0, sampleRate: referenceRate) }
            for f in grid {
                let weight = k.reduce(0) { $0 + $1.response(at: f, sampleRate: referenceRate) }
                let curve = filters.reduce(0) { $0 + $1.response(at: f, sampleRate: referenceRate) }
                before += pow(10, weight / 10)
                after += pow(10, (weight + curve) / 10)
            }
        }
        return 10 * log10(after / before)
    }
}

/// RBJ cookbook biquad, normalised so a0 == 1.
public struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

    init() {}

    public init(_ band: Band, sampleRate: Double) {
        let f = min(max(band.frequency, 1), sampleRate * 0.45)
        let A = pow(10, band.gain / 40)
        let w = 2 * Double.pi * f / sampleRate
        let cw = cos(w), sw = sin(w)
        let alpha = sw / (2 * max(band.q, 0.05))
        var a0 = 1.0
        switch band.kind {
        case .peak:
            b0 = 1 + alpha * A; b1 = -2 * cw; b2 = 1 - alpha * A
            a0 = 1 + alpha / A; a1 = -2 * cw; a2 = 1 - alpha / A
        case .lowShelf:
            let s = 2 * sqrt(A) * alpha
            b0 = A * ((A + 1) - (A - 1) * cw + s); b1 = 2 * A * ((A - 1) - (A + 1) * cw); b2 = A * ((A + 1) - (A - 1) * cw - s)
            a0 = (A + 1) + (A - 1) * cw + s; a1 = -2 * ((A - 1) + (A + 1) * cw); a2 = (A + 1) + (A - 1) * cw - s
        case .highShelf:
            let s = 2 * sqrt(A) * alpha
            b0 = A * ((A + 1) + (A - 1) * cw + s); b1 = -2 * A * ((A - 1) + (A + 1) * cw); b2 = A * ((A + 1) + (A - 1) * cw - s)
            a0 = (A + 1) - (A - 1) * cw + s; a1 = 2 * ((A - 1) - (A + 1) * cw); a2 = (A + 1) - (A - 1) * cw - s
        case .lowCut:
            b0 = (1 + cw) / 2; b1 = -(1 + cw); b2 = (1 + cw) / 2
            a0 = 1 + alpha; a1 = -2 * cw; a2 = 1 - alpha
        case .highCut:
            b0 = (1 - cw) / 2; b1 = 1 - cw; b2 = (1 - cw) / 2
            a0 = 1 + alpha; a1 = -2 * cw; a2 = 1 - alpha
        case .notch:
            b0 = 1; b1 = -2 * cw; b2 = 1
            a0 = 1 + alpha; a1 = -2 * cw; a2 = 1 - alpha
        }
        b0 /= a0; b1 /= a0; b2 /= a0; a1 /= a0; a2 /= a0
    }

    /// The two filters of ITU-R BS.1770 K-weighting, derived for any sample rate.
    static func kWeighting(sampleRate: Double) -> [Biquad] {
        var shelf = Biquad()
        do {
            let k = tan(.pi * 1681.974450955533 / sampleRate), q = 0.7071752369554196
            let vh = pow(10, 3.999843853973347 / 20), vb = pow(vh, 0.4996667741545416)
            let a0 = 1 + k / q + k * k
            shelf.b0 = (vh + vb * k / q + k * k) / a0
            shelf.b1 = 2 * (k * k - vh) / a0
            shelf.b2 = (vh - vb * k / q + k * k) / a0
            shelf.a1 = 2 * (k * k - 1) / a0
            shelf.a2 = (1 - k / q + k * k) / a0
        }
        var highPass = Biquad()
        do {
            let k = tan(.pi * 38.13547087602444 / sampleRate), q = 0.5003270373238773
            let a0 = 1 + k / q + k * k
            highPass.b0 = 1; highPass.b1 = -2; highPass.b2 = 1
            highPass.a1 = 2 * (k * k - 1) / a0
            highPass.a2 = (1 - k / q + k * k) / a0
        }
        return [shelf, highPass]
    }

    /// Magnitude response in dB at `freq`.
    public func response(at freq: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * freq / sampleRate
        let c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w)
        let nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2)
        let dr = 1 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2)
        return 10 * log10(max((nr * nr + ni * ni) / (dr * dr + di * di), 1e-12))
    }
}
