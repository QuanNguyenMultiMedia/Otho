import XCTest
@testable import TonalCore

final class CoreTests: XCTestCase {
    let rate = 48000.0

    func sine(_ f: Double, _ amp: Float, seconds: Double, rate: Double = 48000) -> [Float] {
        (0..<Int(seconds * rate)).flatMap { i -> [Float] in
            let v = amp * Float(sin(2 * .pi * f * Double(i) / rate)); return [v, v]
        }
    }
    /// Renders strips block by block and returns interleaved output.
    func render(_ dsp: DSP, _ inputs: [[Float]], block: Int = 512, each: ((Int) -> Void)? = nil) -> [Float] {
        var out: [Float] = []
        let frames = inputs[0].count / 2
        var at = 0
        while at < frames {
            let n = min(block, frames - at)
            each?(at)
            dsp.begin(frames: n)
            for (t, x) in inputs.enumerated() {
                x.withUnsafeBufferPointer { dsp.add(strip: t, $0.baseAddress! + at * 2, channels: 2, frames: n) }
            }
            dsp.finish(frames: n)
            out += UnsafeBufferPointer(start: dsp.output, count: n * 2)
            at += n
        }
        return out
    }
    func db(_ x: ArraySlice<Float>) -> Double {
        10 * log10(max(x.reduce(0.0) { $0 + Double($1 * $1) } / Double(x.count), 1e-15))
    }

    func testBuiltInCurvesPassThroughTheirPointsWithoutDips() {
        let bass = Preset.builtIn[1], loud = Preset.builtIn[4]
        for (p, targets) in [(bass, [6, 5, 3.5, 1.5, 0, 0, 0, 0, 0, 0]), (loud, [5, 3.5, 1, 0, -1, 0, 0, 1, 3, 4])] as [(Preset, [Double])] {
            for (f, t) in zip(Preset.graphicFrequencies, targets) {
                XCTAssertEqual(Curve.response(p.bands, at: f), t, accuracy: 0.15, "\(p.name) at \(f)")
            }
            // Between neighbouring points the curve stays near the span of the two.
            for i in 0..<9 {
                let lo = min(targets[i], targets[i + 1]) - 1, hi = max(targets[i], targets[i + 1]) + 1
                for s in 1..<8 {
                    let f = Preset.graphicFrequencies[i] * pow(2, Double(s) / 8)
                    let r = Curve.response(p.bands, at: f)
                    XCTAssertTrue((lo...hi).contains(r), "\(p.name) at \(f): \(r)")
                }
            }
        }
        XCTAssertTrue(Preset.flat.isFlat)
    }

    func testPreampCoversTheSummedPeak() {
        let bands = [Band(kind: .peak, frequency: 1000, gain: 6, q: 1), Band(kind: .peak, frequency: 1100, gain: 6, q: 1)]
        XCTAssertLessThan(Curve.preamp(bands), -11)
        XCTAssertEqual(Curve.preamp([Band(kind: .peak, frequency: 1000, gain: -6, q: 1)]), 0, accuracy: 0.01)
    }

    func testEveryFilterRendersItsCurvePerEar() {
        for kind in FilterKind.allCases {
            let band = Band(kind: kind, frequency: 1000, gain: -8, q: 0.9, channel: .left)
            let dsp = DSP(sampleRate: rate, strips: 1)
            dsp.set(MasterSettings(bands: [band])); dsp.prepare()
            let x = sine(1700, 0.4, seconds: 1), out = render(dsp, [x])
            let l = stride(from: 48000, to: 96000, by: 2).map { out[$0] }, r = stride(from: 48001, to: 96000, by: 2).map { out[$0] }
            XCTAssertEqual(db(l[...]) - db(x[...]), Curve.response([band], at: 1700), accuracy: 0.1, "\(kind)")
            XCTAssertEqual(db(r[...]), db(x[...]), accuracy: 0.02, "\(kind)")
        }
    }

    func testDraggingPutsTheCurveUnderThePointer() {
        for kind in FilterKind.allCases where kind != .notch {
            for channel in Channel.allCases {
                var bands = Preset.builtIn[4].bands
                bands.append(Band(kind: .peak, frequency: 700, gain: 4, q: 1, channel: .right))
                bands.append(Band(kind: kind, frequency: 900, gain: 0, q: 0.7, channel: channel))
                let i = bands.count - 1
                bands[i] = Curve.fit(band: i, in: bands, to: 3)
                XCTAssertEqual(Curve.level(band: i, in: bands), 3, accuracy: 0.01, "\(kind) \(channel)")
            }
        }
    }

    func testBalanceMonoAndCrossfeed() {
        func levels(_ change: (inout StageSettings) -> Void, f: Double = 200) -> (Double, Double) {
            var stage = StageSettings(); change(&stage)
            let dsp = DSP(sampleRate: rate, strips: 1)
            dsp.set(MasterSettings(stage: stage)); dsp.prepare()
            var x = sine(f, 0.4, seconds: 1)
            for i in stride(from: 1, to: x.count, by: 2) { x[i] = 0 }  // left only
            let out = render(dsp, [x])
            let l = stride(from: 48000, to: 96000, by: 2).map { out[$0] }, r = stride(from: 48001, to: 96000, by: 2).map { out[$0] }
            return (db(l[...]), db(r[...]))
        }
        let plain = levels { _ in }
        XCTAssertLessThan(plain.1, -100)
        XCTAssertLessThan(levels { $0.balance = 1 }.0, -100)
        let mono = levels { $0.mono = true }
        XCTAssertEqual(mono.0, mono.1, accuracy: 0.01)
        // The far ear hears lows, and much less of the highs.
        let low = levels({ $0.crossfeed = true }), high = levels({ $0.crossfeed = true }, f: 6000)
        XCTAssertEqual(low.0 - low.1, 5, accuracy: 3)
        XCTAssertGreaterThan(high.0 - high.1, 15)
    }

    func testParametricTextRoundTrips() {
        let p = Preset(name: "X", bands: [Band(kind: .lowCut, frequency: 30, gain: 0, q: 0.7), Band(kind: .peak, frequency: 900, gain: -3.5, q: 1.4),
                                          Band(kind: .highShelf, frequency: 9000, gain: 2, q: 0.7, channel: .left), Band(kind: .notch, frequency: 60, gain: 0, q: 8, channel: .right)])
        XCTAssertTrue(Preset.parseAutoEQ(p.parametricText, name: "X")!.sameSound(as: p), p.parametricText)
    }

    func testTypedNumbersReadTheSameWithEitherDecimalSign() {
        for (text, want) in [("1.5", 1.5), ("1,5", 1.5), ("-3,5", -3.5), ("−3.5", -3.5), ("1500", 1500), ("2k", 2000), ("1,5k", 1500), ("6 dB", 6)] {
            XCTAssertEqual(NumberEntry.parse(text), want, text)
        }
        for text in ["4.472", "4,472", "4 472", "4472 Hz"] { XCTAssertEqual(NumberEntry.parse(text, grouped: true), 4472, text) }
        XCTAssertEqual(NumberEntry.parse("62.5", grouped: true), 62.5)
        XCTAssertEqual(NumberEntry.parse("1.234.567,8"), 1234567.8)
        XCTAssertEqual(NumberEntry.parse("0.707"), 0.707)
        XCTAssertNil(NumberEntry.parse("abc"))
        XCTAssertNil(NumberEntry.parse(""))
    }

    func testOutputChannels() {
        func play(_ map: OutputMap, _ buffers: [Int]) -> [Float] {
            let stereo: [Float] = [1, 0.5]
            var first = 0
            return buffers.flatMap { channels in
                var out = [Float](repeating: 9, count: channels)
                map.write(stereo, frames: 1, to: &out, channels: channels, first: first, total: buffers.reduce(0, +))
                first += channels
                return out
            }
        }
        XCTAssertEqual(play(OutputMap(), [2]), [1, 0.5])
        XCTAssertEqual(play(OutputMap(), [1]), [0.75], "a mono headset hears both sides")
        XCTAssertEqual(play(OutputMap(), [1, 1]), [1, 0.5])
        XCTAssertEqual(play(OutputMap(left: 2, right: 3), [4]), [0, 0, 1, 0.5])
        XCTAssertEqual(play(OutputMap(left: 2, right: 3), [2]), [1, 0.5], "a pair the output doesn't have")
        XCTAssertEqual(play(OutputMap(mirrored: true), [2, 2]), [1, 0.5, 1, 0.5])
        XCTAssertEqual(play(OutputMap(mirrored: true), [1, 2]), [1, 1, 0.5], "a mono device first doesn't swap the next one")
    }

    func testNewBandsDoNotLandOnExistingOnes() {
        XCTAssertEqual(Curve.openFrequency(among: []), 1000)
        var bands = Preset.builtIn[0].bands
        while bands.count < Preset.maxBands {
            let f = Curve.openFrequency(among: bands)
            XCTAssertFalse(bands.contains { abs(log2($0.frequency / f)) < 0.1 }, "\(f)")
            bands.append(Band(kind: .peak, frequency: f, gain: 0, q: 1))
        }
    }

    func testANewPresetNeverTakesAnotherOnesName() {
        XCTAssertEqual(Preset.freeName("Desk", among: ["Flat"]), "Desk")
        XCTAssertEqual(Preset.freeName("Desk", among: ["Flat", "Desk", "Desk 2"]), "Desk 3")
    }

    func testEachOutputKeepsItsOwnSound() {
        var p = OutputProfile(tone: Preset.builtIn[1])
        XCTAssertNil(p.custom)
        p.shape(p.tone)  // a click that changes nothing
        XCTAssertEqual(p.tone.name, "Bass")
        var changed = p.tone
        changed.bands[0].gain = 9
        p.shape(changed)
        XCTAssertEqual(p.tone.name, OutputProfile.customName)
        let before = p
        p.pick(Preset.builtIn[2]); p.pick(Preset.builtIn[3])
        XCTAssertEqual(p.tone.name, "Treble")
        XCTAssertEqual(p.custom?.bands[0].gain, 9)
        p.pick(p.custom!)
        XCTAssertEqual(p, before)
        // Undo brings back an own sound that a later change replaced.
        p.pick(Preset.builtIn[2])
        let picked = p
        changed.bands[0].gain = -3
        p.shape(changed)
        XCTAssertEqual(p.custom?.bands[0].gain, -3)
        p.takeSound(of: picked)
        XCTAssertEqual(p, picked)
    }

    func testOldChangedSoundsBecomeTheOutputsOwn() throws {
        var s = SavedState(), changed = Preset.builtIn[1], mine = Preset.builtIn[2]
        changed.bands[0].gain = 9
        mine.name = OutputProfile.customName
        s.presets = [mine]
        s.outputs = ["a": OutputProfile(tone: changed), "b": OutputProfile(tone: Preset.builtIn[1]), "c": OutputProfile()]
        s.nameCustomSounds()
        XCTAssertEqual(s.presets.map(\.name), ["Custom 2"])
        XCTAssertEqual(s.outputs.mapValues(\.tone.name), ["a": "Custom", "b": "Bass", "c": "Flat"])
        s.outputs["a"]!.pick(.flat)
        XCTAssertEqual(try JSONDecoder().decode(SavedState.self, from: JSONEncoder().encode(s)), s)
        let once = s
        s.nameCustomSounds()
        XCTAssertEqual(s, once)
    }

    func testVersions() {
        XCTAssertTrue(Version.isNewer("v1.10", than: "1.9"))
        XCTAssertTrue(Version.isNewer("v1.2.1", than: "1.2"))
        XCTAssertFalse(Version.isNewer("v1.2", than: "1.2.0"))
        XCTAssertFalse(Version.isNewer("nightly", than: "1.2"))
    }

    func testRenderedGainMatchesTheCurve() {
        let dsp = DSP(sampleRate: rate, strips: 1)
        let bands = [Band(kind: .peak, frequency: 1000, gain: -9, q: 1)]
        dsp.set(MasterSettings(bands: bands)); dsp.prepare()
        let out = render(dsp, [sine(1000, 0.5, seconds: 1)])
        XCTAssertEqual(db(out.suffix(48000)) - db(sine(1000, 0.5, seconds: 0.5)[...]), -9, accuracy: 0.05)
    }

    func testEQChangesGlideWithoutClicks() {
        // A 60 Hz tone has a tiny slope, so any click shows as a jump in the second difference.
        func roughness(_ change: Bool) -> Float {
            let dsp = DSP(sampleRate: rate, strips: 1)
            dsp.prepare()
            let out = render(dsp, [sine(60, 0.3, seconds: 2)]) { at in
                guard change, at == 512 * 100 else { return }
                dsp.set(MasterSettings(bands: [Band(kind: .lowShelf, frequency: 200, gain: -12, q: 0.7)]))
            }
            let l = stride(from: 0, to: out.count, by: 2).map { out[$0] }
            return (40000..<l.count - 2).map { abs(l[$0] - 2 * l[$0 + 1] + l[$0 + 2]) }.max()!
        }
        XCTAssertLessThan(roughness(true), roughness(false) * 6)
    }

    func testLimiterHoldsTheCeilingAndLeavesQuietSoundAlone() {
        var limiter = Limiter(sampleRate: rate); defer { limiter.deallocate() }
        var seed: UInt64 = 7
        var loud = (0..<96000).map { i -> Float in
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return (Float(seed >> 40) / Float(1 << 24) * 2 - 1) * (i % 9000 < 300 ? 6 : 0.5)
        }
        _ = loud.withUnsafeMutableBufferPointer { limiter.process($0.baseAddress!, frames: 48000) }
        XCTAssertLessThanOrEqual(loud.map(abs).max()!, Limiter.ceiling + 1e-4)
        limiter.reset()
        let quiet = sine(440, 0.9, seconds: 0.5)
        var x = quiet
        XCTAssertEqual(x.withUnsafeMutableBufferPointer { limiter.process($0.baseAddress!, frames: 24000) }, 0)
        let d = limiter.latency * 2
        for i in 0..<(quiet.count - d) { XCTAssertEqual(x[i + d], quiet[i], accuracy: 1e-6) }
    }

    func testLoudnessMatchesTheStandard() {
        // BS.1770: a 997 Hz stereo sine at -20 dBFS peak reads -20 LUFS, at any sample rate.
        for r in [44100.0, 48000, 96000] {
            var m = Loudness(sampleRate: r)
            sine(997, 0.1, seconds: 3, rate: r).withUnsafeBufferPointer { m.measure($0.baseAddress!, frames: $0.count / 2) }
            XCTAssertEqual(m.momentary, -20, accuracy: 0.15)
        }
    }

    func testLevellingBringsAppsTogether() {
        func level(_ amp: Float) -> Double {
            let dsp = DSP(sampleRate: rate, strips: 1)
            dsp.set(MasterSettings(levels: true)); dsp.prepare()
            return db(render(dsp, [sine(997, amp, seconds: 5)]).suffix(48000))
        }
        XCTAssertEqual(level(0.5), level(0.08), accuracy: 0.3)
    }

    func testSilenceDoesNotRaiseTheLevel() {
        let dsp = DSP(sampleRate: rate, strips: 1)
        dsp.set(MasterSettings(levels: true)); dsp.prepare()
        _ = render(dsp, [sine(997, 0.16, seconds: 3)])
        let before = DSP.levelGain(dsp.history(strip: 0))
        _ = render(dsp, [[Float](repeating: 0, count: 960000)])
        XCTAssertEqual(DSP.levelGain(dsp.history(strip: 0)), before, accuracy: 0.05)
    }

    func testCallsTurnOtherAppsDownAndBackUp() {
        let dsp = DSP(sampleRate: rate, strips: 2)
        dsp.set(StripSettings(isCall: true), strip: 1)
        dsp.set(MasterSettings(ducks: true)); dsp.prepare()
        let music = sine(500, 0.3, seconds: 8)
        var call = sine(3000, 0.05, seconds: 3); call += [Float](repeating: 0, count: music.count - call.count)
        let out = render(dsp, [music, call])
        let during = db(out[(2 * 96000)..<(2 * 110000)]), after = db(out.suffix(48000))
        // What is left is the music at a quarter of its level plus the call itself.
        let expected = 10 * log10((pow(0.3 / 4, 2) + pow(0.05, 2)) / 2)
        XCTAssertEqual(during, expected, accuracy: 0.3)
        XCTAssertEqual(after, db(music.suffix(48000)), accuracy: 0.2)
    }

    func testNonFiniteInputIsSilencedAndRecovers() {
        let dsp = DSP(sampleRate: rate, strips: 1); dsp.prepare()
        var bad = sine(440, 0.3, seconds: 0.2); bad[4000] = .nan
        XCTAssertTrue(render(dsp, [bad]).allSatisfy(\.isFinite))
        XCTAssertFalse(dsp.faulted, "a broken app doesn't stop the output")
        dsp.set(MasterSettings(volume: .infinity))
        XCTAssertTrue(render(dsp, [bad]).allSatisfy(\.isFinite))
        XCTAssertTrue(dsp.faulted)
        dsp.set(MasterSettings())
        dsp.requestRestart()
        let out = render(dsp, [sine(440, 0.3, seconds: 1)])
        XCTAssertFalse(dsp.faulted)
        XCTAssertEqual(db(out.suffix(20000)), db(sine(440, 0.3, seconds: 0.2)[...]), accuracy: 0.2)
    }

    func testOriginalAndTastingPlayEquallyLoud() {
        let p = OutputProfile(tone: Preset.builtIn[1])
        let eq = Sound.output(p, enabled: true, listening: .normal), raw = Sound.output(p, enabled: true, listening: .original)
        XCTAssertEqual(eq.preamp + Curve.loudness(eq.bands), raw.preamp, accuracy: 0.01)
        let t = TasteTest(moreIsA: true)
        let a = Sound.output(p, enabled: true, listening: .tasting(t, .a)), b = Sound.output(p, enabled: true, listening: .tasting(t, .b))
        XCTAssertEqual(a.preamp + Curve.loudness(a.bands), b.preamp + Curve.loudness(b.bands), accuracy: 0.01)
        for s in [a, b] { XCTAssertLessThanOrEqual(s.preamp, Curve.preamp(s.bands) + 0.01) }
    }

    func testTasteTestFollowsAConsistentListener() {
        // Prefers +4 dB bass, 0, -2, and hears no difference in treble.
        let wants: [Double?] = [4, 0, -2, nil]
        var t = TasteTest(moreIsA: false), answers = 0
        while !t.isFinished {
            let i = t.region
            if let w = wants[i] {
                let a = abs(t.bands(.a)[i].gain - w), b = abs(t.bands(.b)[i].gain - w)
                t.choose(a < b ? .a : .b, nextMoreIsA: answers % 2 == 0)
            } else { t.choose(nil) }
            answers += 1
        }
        XCTAssertEqual(answers, 10)
        for (band, want) in zip(t.result, wants) { XCTAssertEqual(band.gain, want ?? 0, accuracy: 0.8) }
    }

    func testCatalogParsesBracketsAndBuildsURLs() {
        let c = HeadphoneCatalog(markdown: """
        # Recommended Results
        [full index](./INDEX.md).
        - [1MORE Aero (ANC Off)](./HypetheSonics/GRAS%20RA0045%20in-ear/1MORE%20Aero%20(ANC%20Off))
        - [Sennheiser HD 650](./oratory1990/over-ear/Sennheiser%20HD%20650)
        - [TANGZU Wan'er S.G](./crinacle/711%20in-ear/TANGZU%20Wan'er%20S.G)
        """)
        XCTAssertEqual(c.headphones.count, 3)
        XCTAssertEqual(c.search("hd650", limit: 5).count, 1)
        XCTAssertEqual(c.search("650 senn", limit: 5).first?.name, "Sennheiser HD 650")
        XCTAssertEqual(c.search("aero", limit: 5).first?.profileURL?.absoluteString,
                       Headphone.base + "HypetheSonics/GRAS%20RA0045%20in-ear/1MORE%20Aero%20(ANC%20Off)/1MORE%20Aero%20(ANC%20Off)%20ParametricEQ.txt")
    }

    /// `TONAL_LIVE=1 swift test`: the real list still parses and its profiles still download.
    func testLiveCatalog() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TONAL_LIVE"] != nil)
        let (index, _) = try await URLSession.shared.data(from: HeadphoneCatalog.indexURL)
        let c = HeadphoneCatalog(markdown: String(decoding: index, as: UTF8.self))
        XCTAssertGreaterThan(c.headphones.count, 5000)
        for query in ["hd 650", "wan'er", "aero anc off", "airpods pro 2"] {
            let h = try XCTUnwrap(c.search(query, limit: 1).first, query)
            let (data, _) = try await URLSession.shared.data(from: try XCTUnwrap(h.profileURL))
            XCTAssertNotNil(Preset.parseAutoEQ(String(decoding: data, as: UTF8.self), name: h.name), h.name)
        }
    }

    func testAutoEQParsing() {
        let p = Preset.parseAutoEQ("Preamp: -6.1 dB\r\nFilter 1: ON LSC Fc 105 Hz Gain 5.5 dB Q 0.70\nFilter 2: OFF PK Fc 1 Hz Gain 1 dB Q 1\nFilter 3: ON PK Fc 2000 Hz Gain -3 dB Q 1.4", name: "X")
        XCTAssertEqual(p?.bands.map(\.gain), [5.5, -3])
        XCTAssertNil(Preset.parseAutoEQ("hello", name: "X"))
    }

    func testOneBrokenAppLeavesTheOthersPlaying() {
        let dsp = DSP(sampleRate: rate, strips: 2)
        dsp.prepare()
        let good = sine(440, 0.3, seconds: 1)
        let out = render(dsp, [good, [Float](repeating: .nan, count: good.count)])
        XCTAssertGreaterThan(dsp.droppedBlocks, 0)
        XCTAssertEqual(db(out.suffix(20000)), db(good.suffix(20000)), accuracy: 0.1)
        XCTAssertGreaterThan(dsp.lastCallback, 0)
    }

    func testRetriesSlowDownAndEnd() {
        var r = RouteRetry(), waits: [TimeInterval] = []
        while !r.gaveUp { r.failed(); if !r.gaveUp { waits.append(r.delay) } }
        XCTAssertEqual(waits, [2, 4, 8, 16, 30, 30, 30, 30])
        XCTAssertGreaterThan(waits.reduce(0, +), 90, "coreaudiod can take this long after login")
    }

    func testOneBadSettingDoesNotCostTheRest() throws {
        let d = UserDefaults(suiteName: "tonal.tests.bad")!
        d.removePersistentDomain(forName: "tonal.tests.bad")
        defer { d.removePersistentDomain(forName: "tonal.tests.bad") }
        let band = #"{"id":"6F0E5A0C-6C5B-4B8E-9C53-0D2A7C1D2E3F","kind":"PK","frequency":100,"gain":500,"q":0}"#
        let saved = #"{"enabled":"yes","levels":true,"apps":{"a":{"volume":0.2},"b":{"volume":"loud"},"c":{"volume":40}},"presets":[{"name":1},{"name":"Mine","bands":[]}],"shortcuts":{"later":{"keyCode":1,"modifiers":0,"label":"A"},"toggle":{"keyCode":2,"modifiers":0,"label":"B"}},"outputs":{"DAC":{"volume":0.3,"tone":{"name":"X","bands":[\#(band)]}}}}"#
        d.set(Data(saved.utf8), forKey: "settings")
        let s = SavedState.load(from: d, currentOutput: "DAC")
        XCTAssertTrue(s.enabled && s.levels)
        XCTAssertEqual(s.apps.mapValues(\.volume), ["a": 0.2, "c": 2])
        XCTAssertEqual(s.presets.map(\.name), ["Mine"])
        XCTAssertEqual(Array(s.shortcuts.keys), [.toggle])
        XCTAssertEqual(s.outputs["DAC"]?.volume, 0.3)
        XCTAssertEqual(s.outputs["DAC"]?.tone.bands.first?.gain, 24)
        XCTAssertEqual(s.outputs["DAC"]?.tone.bands.first?.q, 0.05)
        XCTAssertEqual(d.data(forKey: SavedState.rejectedKey), Data(saved.utf8))
        // Settings that can't be written leave the last good ones in place.
        var broken = s
        broken.apps["a"]?.volume = .nan
        broken.save(to: d)
        XCTAssertNotNil(d.data(forKey: "settings"))
    }

    func testLoudnessNextToTheUntouchedSound() {
        XCTAssertEqual(Sound.loudness(OutputProfile(volume: 0.25), enabled: true), 0.25, accuracy: 0.01)
        XCTAssertLessThan(Sound.loudness(OutputProfile(tone: Preset.builtIn[1]), enabled: true), 1)
        XCTAssertEqual(Sound.loudness(OutputProfile(tone: Preset.builtIn[1]), enabled: false), 1)
    }

    func testTipIsCountedOnlyOnceConfirmed() throws {
        var ask = DonationAsk()
        ask.leave(for: 5)
        XCTAssertEqual(ask.unsure, 5); XCTAssertEqual(ask.given, 0); XCTAssertFalse(ask.isDue)
        ask.forget()
        XCTAssertNil(ask.unsure); XCTAssertEqual(ask.given, 0)
        ask.leave(for: 10); ask.confirm(); ask.confirm()
        XCTAssertNil(ask.unsure); XCTAssertEqual(ask.given, 10)
        // Saved by a version without tips.
        XCTAssertEqual(try JSONDecoder().decode(DonationAsk.self, from: Data(#"{"days":14,"isAnswered":false}"#.utf8)).isDue, true)
    }

    func testOnlyNewListenersAreWelcomed() throws {
        XCTAssertFalse(SavedState().isWelcomed)
        XCTAssertTrue(try JSONDecoder().decode(SavedState.self, from: Data(#"{"enabled":true}"#.utf8)).isWelcomed)
    }

    func testDonationIsAskedOnceAfterTwoWeeksOfUse() throws {
        var state = SavedState()
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        func run(day: Int) { for hour in [1.0, 20] { state.donationAsk.ran(on: Date(timeIntervalSince1970: (Double(day) * 24 + hour) * 3600), calendar: utc) } }
        for day in 0..<13 { run(day: day * 3) }
        XCTAssertFalse(state.donationAsk.isDue)
        run(day: 60)
        XCTAssertTrue(state.donationAsk.isDue)
        state.donationAsk.answer()
        run(day: 90)
        let saved = try JSONDecoder().decode(SavedState.self, from: JSONEncoder().encode(state))
        XCTAssertFalse(saved.donationAsk.isDue)
    }

    func testSettingsMigrateAndRoundTrip() throws {
        let d = UserDefaults(suiteName: "tonal.tests")!
        d.removePersistentDomain(forName: "tonal.tests")
        defer { d.removePersistentDomain(forName: "tonal.tests") }
        // As written by 1.0, preamp included.
        let old = #"{"name":"HD 650","preamp":-5,"bands":[{"id":"6F0E5A0C-6C5B-4B8E-9C53-0D2A7C1D2E3F","kind":"PK","frequency":100,"gain":5,"q":1}]}"#
        d.set(Data(old.utf8), forKey: "preset")
        d.set(["com.a": 0.0, "com.b": 0.5], forKey: "appVolumes")
        d.set(0.8, forKey: "master"); d.set(false, forKey: "enabled")
        let s = SavedState.load(from: d, currentOutput: "DAC")
        XCTAssertFalse(s.enabled)
        XCTAssertEqual(s.apps["com.a"]?.volume, 0)
        XCTAssertEqual(s.outputs["DAC"]?.volume, 0.8)
        XCTAssertEqual(s.outputs["DAC"]?.tone.bands.first?.gain, 5)
        s.save(to: d)
        XCTAssertEqual(SavedState.load(from: d, currentOutput: "Other"), s)
        // As written by 1.1: no channel, stage or shortcuts.
        let v11 = #"{"enabled":true,"levels":true,"ducks":false,"apps":{},"presets":[],"outputs":{"DAC":{"volume":0.7,"tone":{"name":"X","bands":[{"id":"6F0E5A0C-6C5B-4B8E-9C53-0D2A7C1D2E3F","kind":"PK","frequency":100,"gain":5,"q":1}]}}}}"#
        d.set(Data(v11.utf8), forKey: "settings")
        let old11 = SavedState.load(from: d, currentOutput: "Other")
        XCTAssertTrue(old11.levels)
        XCTAssertEqual(old11.outputs["DAC"]?.tone.bands.first?.channel, .both)
    }

    func testSpectrumPutsATonePeakInTheRightPlace() {
        let tap = SpectrumTap(), a = SpectrumAnalyzer()
        sine(1000, 0.25, seconds: 0.2).withUnsafeBufferPointer { tap.write($0.baseAddress!, frames: 9600) }
        let levels = a.update(from: tap, sampleRate: rate, at: 0)
        let peak = levels.indices.max { levels[$0] < levels[$1] }!
        XCTAssertEqual(20 * pow(1000, Double(peak) / Double(SpectrumAnalyzer.points - 1)), 1000, accuracy: 100)
        XCTAssertEqual(levels[peak], 1, accuracy: 0.05)
    }

    func testRouteRunsThroughSilenceWhileSomeoneIsThere() {
        func rests(_ silent: Double, _ idle: Double, bluetooth: Bool = false) -> Bool { RestRule.shouldRest(silent: silent, userIdle: idle, isBluetooth: bluetooth) }
        XCTAssertFalse(rests(3600, 5))
        XCTAssertFalse(rests(5, 600))
        XCTAssertTrue(rests(11, 61))
        XCTAssertFalse(rests(30, 5, bluetooth: true))
        XCTAssertTrue(rests(61, 5, bluetooth: true))
    }

    func testRenderCost() {
        // 16 apps, each with ten bands, plus a full output chain.
        let dsp = DSP(sampleRate: rate, strips: 16)
        let bands = Preset.builtIn[1].bands
        for i in 0..<16 { dsp.set(StripSettings(bands: bands), strip: i) }
        dsp.set(MasterSettings(bands: (0..<96).map { bands[$0 % 10] }, preamp: -80, levels: true, ducks: true)); dsp.prepare()
        let x = sine(440, 0.1, seconds: 2)
        let began = Date()
        _ = render(dsp, Array(repeating: x, count: 16))
        print("RENDER COST: \(String(format: "%.2f", Date().timeIntervalSince(began) / 2 * 100))% of real time")
    }
}
