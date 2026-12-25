#if DEBUG
import SwiftUI
import TonalCore

/// `--snapshot <folder>`: renders the panel in every state, light and dark, from fixed content, and quits.
@MainActor
enum Snapshot {
    nonisolated static func runIfAsked() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count { MainActor.assumeIsolated { render(to: URL(fileURLWithPath: args[i + 1]), only: i + 2 < args.count ? args[i + 2] : nil) } }
        if args.contains("--keys") { MainActor.assumeIsolated { pressKeys() } }
        if let i = args.firstIndex(of: "--motion"), i + 1 < args.count { MainActor.assumeIsolated { film(to: URL(fileURLWithPath: args[i + 1]), only: i + 2 < args.count ? args[i + 2] : nil) } }
    }

    /// Shows a window off the screen. Mission Control would zoom out until it fits, so it is told to leave it alone.
    /// Not `.transient`: Mission Control hides those, and the picture comes out blank.
    private static func show(_ window: NSWindow) {
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.orderFrontRegardless()
    }

    /// `--snapshot <folder> [name]`: a picture of every state of the panel, or of those whose name starts so.
    private static func render(to folder: URL, only: String?) {
        _ = NSApplication.shared
        for (name, prepare) in states where only.map(name.hasPrefix) ?? true {
            for dark in [true, false] {
                let store = makeStore(needsPermission: name == "welcome")
                prepare(store)
                if name.hasPrefix("sounds") { store.expanded = .sounds }
                let host = NSHostingView(rootView: PanelView(selected: name == "bands" ? store.profile.tone.bands.last?.id : nil, naming: name == "sounds-new", isAdding: name == "adding", thanked: name == "thanks" ? 5 : nil).environmentObject(store).environment(\.controlActiveState, .key).background(alignment: .leading) { PanelGround() })
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let window = NSWindow(contentRect: .init(origin: .init(x: -5000, y: -5000), size: host.fittingSize),
                                      styleMask: .borderless, backing: .buffered, defer: false)
                window.appearance = host.appearance
                window.contentView = host
                show(window)
                RunLoop.main.run(until: Date().addingTimeInterval(1.6))   // the form has stood up
                window.setContentSize(host.fittingSize)
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                picture(of: host, scale: 2, to: folder.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
                window.orderOut(nil)
            }
        }
        let size = StatusPanel.icon.size, scale = 2.0
        if let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            ctx.scaleBy(x: scale, y: scale)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            StatusPanel.icon.draw(in: NSRect(origin: .zero, size: size))
            if let image = ctx.makeImage() {
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("menubar.png"))
            }
        }
        exit(0)
    }

    private static func picture(of host: NSView, scale: CGFloat, to file: URL) {
        // Its size is part of what moves: settle it before the picture is measured.
        host.layoutSubtreeIfNeeded()
        // The window server has what the graphics chip drew. The view alone doesn't.
        if let window = host.window, let copy = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") {
            typealias Copy = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            CATransaction.flush()
            if let image = unsafeBitCast(copy, to: Copy.self)(.null, 8, UInt32(window.windowNumber), 1 | 8)?.takeRetainedValue(), image.width > 1 {
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: file)
                return
            }
        }
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * scale), pixelsHigh: Int(host.bounds.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
        rep.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: file)
    }

    /// `--keys`: presses keys in the real panel, off the screen, and says what they did to the curve.
    private static func pressKeys() {
        _ = NSApplication.shared
        let store = makeStore(), room = NSRect(x: -6000, y: -6000, width: 2000, height: 1600)
        let panel = StatusPanel.makePanel(store: store, left: room.minX, top: room.maxY, room: room)
        panel.isFilmed = true
        show(panel)
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        var failed = false
        func press(_ name: String, _ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = [], _ isRight: (_ old: [Band], _ new: [Band]) -> Bool) {
            let old = store.profile.tone.bands
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                 context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code).map(panel.sendEvent)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            let ok = isRight(old, store.profile.tone.bands)
            failed = failed || !ok
            print(ok ? "ok  " : "FAIL", name)
        }
        press("Tab selects the first point", 48, "\t") { $0 == $1 }
        press("Right moves it", 124, "\u{F703}", [.function, .numericPad]) { $1[0].frequency > $0[0].frequency }
        press("Left moves it back", 123, "\u{F702}", [.function, .numericPad]) { $1[0].frequency < $0[0].frequency }
        press("Up raises it", 126, "\u{F700}", [.function, .numericPad]) { $1[0].gain > $0[0].gain }
        press("Shift Down lowers it a little", 125, "\u{F701}", [.shift, .function, .numericPad]) { $1[0].gain < $0[0].gain && $1[0].gain > $0[0].gain - 0.4 }
        press("Tab goes to the second", 48, "\t") { $0 == $1 }
        press("Shift Tab goes back", 48, "\u{19}", .shift) { $0 == $1 }
        press("Delete removes the first", 51, "\u{7F}") { Array($0.dropFirst()) == $1 }
        exit(failed ? 1 : 0)
    }

    /// `--motion <folder> [name]`: the real panel, off the screen, changing; a picture every few hundredths of a second.
    private static func film(to folder: URL, only: String?) {
        _ = NSApplication.shared
        let changes: [(String, PanelView, (Store) -> Void, ((Store) -> Void)?)] = [
            // Without a change of its own: a click, on the sound's name or on the plus.
            ("sounds", PanelView(), { _ in }, nil),
            ("sounds-close", PanelView(), { $0.expanded = .sounds }, nil),
            ("band", PanelView(), { $0.expanded = .sounds }, nil),
            ("band-open", PanelView(), { _ in }, nil),
            ("output", PanelView(), { _ in }, { $0.expanded = .output }),
            ("headphones", PanelView(), { _ in }, { $0.expanded = .headphones }),
            ("open", PanelView(), { _ in }, { _ in }),
            ("splash", PanelView(isFirst: true), { _ in }, { _ in }),
            ("splash-welcome", PanelView(isFirst: true), { $0.settings.isWelcomed = false }, { _ in }),
            ("welcome-end", PanelView(), { $0.settings.isWelcomed = false }, { s in withAnimation(Motion.reveal) { s.settings.isWelcomed = true; s.expanded = .sounds } }),
            ("thanks", PanelView(thanked: 5), { _ in }, { _ in }),
            ("sound", PanelView(), { $0.expanded = .sounds }, { $0.pick(Preset.builtIn[1].following($0.profile.tone)) }),
            ("pick", PanelView(), { $0.expanded = .sounds }, { s in withAnimation(Motion.swing) { s.pick(Preset.builtIn[1].following(s.profile.tone)) } }),
            ("tasting-end", PanelView(), { $0.startTasting() }, { $0.listening = .normal }),
            ("off", PanelView(), { _ in }, { $0.settings.enabled = false }),
            ("settings", PanelView(), { _ in }, { $0.expanded = .shortcuts }),
            ("settings-close", PanelView(), { $0.expanded = .shortcuts }, { $0.expanded = nil }),
            ("app", PanelView(), { _ in }, { $0.expanded = .app("com.apple.Music") }),
            ("microphone", PanelView(), { $0.microphone.pose(isInstalled: true, devices: microphones) }, { $0.expanded = .microphone }),
            ("error", PanelView(), { _ in }, { $0.error = "Could not switch to Studio Display" }),
            ("tasting", PanelView(), { _ in }, { $0.startTasting() }),
            ("answer", PanelView(), { $0.startTasting() }, { $0.answer(.a) }),
            ("remove", PanelView(), { _ in }, { s in withAnimation(Motion.swing) { _ = s.profile.tone.bands.remove(at: 4) } }),
        ]
        for (name, view, prepare, change) in changes where only.map(name.hasPrefix) ?? true {
            let store = makeStore(needsPermission: name == "splash-welcome"), isSeenFromStart = ["open", "splash", "splash-welcome", "thanks"].contains(name)
            prepare(store)
            let room = NSRect(x: -6000, y: -6000, width: 2000, height: 1600)
            let panel = StatusPanel.makePanel(store: store, left: room.minX, top: room.maxY, room: room, content: view)
            panel.isFilmed = true
            show(panel)
            if !isSeenFromStart { RunLoop.main.run(until: Date().addingTimeInterval(1)) }
            let start = Date(), click = name.hasPrefix("band") ? CGPoint(x: 400, y: 118) : CGPoint(x: 180, y: 87)
            if let change { change(store) } else {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    NSEvent.mouseEvent(with: type, location: CGPoint(x: click.x, y: panel.frame.height - click.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1).map(panel.sendEvent)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                }
            }
            for frame in 0..<(isSeenFromStart ? 36 : 12) {
                RunLoop.main.run(until: start.addingTimeInterval(Double(frame) * 0.05 + 0.01))
                let time = Int(Date().timeIntervalSince(start) * 1000)
                if let host = panel.contentView { picture(of: host, scale: 1, to: folder.appendingPathComponent(String(format: "%@-%03d.png", name, time))) }
            }
            panel.orderOut(nil)
        }
        exit(0)
    }

    private static let microphones = [InputDevice(id: 1, uid: "a", name: "MacBook Pro Microphone", isVirtual: false),
                                      InputDevice(id: 2, uid: "b", name: "Focusrite Scarlett 2i2 USB (4th Generation)", isVirtual: false)]

    private static let states: [(String, (Store) -> Void)] = [
        ("panel", { _ in }),
        ("long", { s in
            s.outputName = "LG UltraFine Display Audio"
            s.profile.tone.name = "Tangzu Wan'er (Emerald)"
            s.apps.append(AudioApp(key: "systemsoundserverd", name: "System sounds", icon: NSWorkspace.shared.icon(forFile: "/System/Applications/System Settings.app"), processes: [1], isPlaying: true, isCall: false))
        }),
        ("edited", { s in
            var p = s.profile.tone
            p.bands[2].gain += 3
            s.shape(p)
            s.settings.apps["com.apple.Music"]?.tone?.bands[0].gain += 2
            s.expanded = .app("com.apple.Music")
        }),
        ("login", { $0.error = Problem("Allow Otho under Login Items to open it at login.", page: .loginItems); $0.expanded = .shortcuts }),
        ("sounds", { s in
            var warm = Preset.builtIn[1], long = s.profile.correction!
            warm.name = "Warm"; long.name = "Tangzu Wan'er (Emerald)"
            s.settings.presets = [warm, long]
            var own = s.profile.tone
            own.bands[2].gain += 3
            s.shape(own)
            s.pick(long)
        }),
        ("adding", { _ in }),
        ("off", { $0.settings.enabled = false }),
        ("sounds-new", { s in
            var warm = Preset.builtIn[1]
            warm.name = "Warm"
            s.settings.presets = [warm]
        }),
        ("output", { $0.expanded = .output; $0.profile.stage.crossfeed = true }),
        ("shortcuts", { $0.settings.shortcuts[.toggle] = Shortcut(keyCode: 14, modifiers: 0, label: "⌃⌥E"); $0.expanded = .shortcuts }),
        ("bands", { s in
            s.profile.tone.name = "Desk"
            s.profile.tone.bands = [Band(kind: .lowCut, frequency: 32, gain: 0, q: 0.7), Band(kind: .notch, frequency: 60, gain: 0, q: 6)]
                + (0..<12).map { Band(kind: .peak, frequency: 90 * pow(1.5, Double($0)), gain: [2, -1.5, 1, -3][$0 % 4], q: 1.6) }
                + [Band(kind: .highShelf, frequency: 9000, gain: 3, q: 0.7, channel: .left), Band(kind: .peak, frequency: 2600, gain: -6, q: 1.2, channel: .right)]
        }),
        ("headphones", { $0.expanded = .headphones }),
        ("donate", { s in for day in 0..<14 { s.settings.donationAsk.ran(on: Date(timeIntervalSince1970: Double(day) * 86_400)) } }),
        ("welcome", { $0.settings.isWelcomed = false }),
        ("headphones-first", { $0.settings.isWelcomed = false; $0.profile.correction = nil }),
        ("tip-question", { $0.settings.donationAsk.leave(for: 5) }),
        ("thanks", { _ in }),
        ("tips", { $0.expanded = .tips }),
        ("tasting", { $0.startTasting() }),
        ("app", { $0.expanded = .app("com.apple.Music") }),
        ("speakers", { s in s.settings = SavedState(); s.settings.isWelcomed = true }),
        ("microphone-new", { $0.expanded = .microphone }),
        ("microphone-open", { $0.microphone.pose(isInstalled: true, devices: microphones); $0.expanded = .microphone }),
        ("microphone-voice", { $0.microphone.pose(isInstalled: true, devices: microphones); $0.expanded = .voice }),
        ("microphone-denied", { $0.microphone.pose(isInstalled: true, devices: microphones, problem: Problem("Allow Otho to use the microphone.", page: .microphone)); $0.expanded = .microphone }),
        ("microphone-none", { $0.microphone.pose(isInstalled: true, problem: "Connect a microphone."); $0.expanded = .microphone }),
        ("error", { $0.error = Problem("Audio capture is off. Allow Otho under Screen & System Audio Recording. (-1)", page: .systemAudio) }),
        ("unusable", { $0.error = .unusableOutput }),
    ]

    private static func makeStore(needsPermission: Bool = false) -> Store {
        var settings = SavedState()
        settings.isWelcomed = true
        settings.levels = true
        settings.ducks = true
        let correction = Preset(name: "Sennheiser HD 650", bands: [
            Band(kind: .lowShelf, frequency: 105, gain: 5.8, q: 0.7), Band(kind: .peak, frequency: 180, gain: -2.6, q: 0.6),
            Band(kind: .peak, frequency: 1300, gain: -1.2, q: 1.8), Band(kind: .peak, frequency: 5600, gain: -2.4, q: 3),
            Band(kind: .highShelf, frequency: 10000, gain: 2.1, q: 0.7),
        ])
        settings.outputs["dac"] = OutputProfile(tone: Preset.builtIn[4], correction: correction, volume: 0.85)
        settings.apps["com.apple.Music"] = AppSettings(volume: 1.2, tone: Preset.builtIn[1])
        settings.apps["com.apple.Safari"] = AppSettings(volume: 0.45)
        func app(_ key: String, _ name: String, _ path: String, call: Bool = false) -> AudioApp {
            AudioApp(key: key, name: name, icon: NSWorkspace.shared.icon(forFile: path), processes: [1], isPlaying: true, isCall: call)
        }
        let store = Store(fixture: settings, outputUID: "dac", outputName: "FiiO KA11", apps: [
            app("com.apple.FaceTime", "FaceTime", "/System/Applications/FaceTime.app", call: true),
            app("com.apple.Music", "Music", "/System/Applications/Music.app"),
            app("com.apple.Safari", "Safari", "/System/Cryptexes/App/System/Applications/Safari.app"),
        ], outputs: [OutputDevice(id: 1, name: "FiiO KA11"), OutputDevice(id: 2, name: "Mac mini Speakers"), OutputDevice(id: 3, name: "Studio Display")], needsPermission: needsPermission)
        store.catalog.use(HeadphoneCatalog(markdown: ["AKG K371", "Apple AirPods Max", "Beyerdynamic DT 770 Pro (80 Ohm)",
                                                      "FiiO FT3 (350 Ohm)", "FiiO FH3", "Moondrop Aria", "Sennheiser HD 600", "Sennheiser HD 650"]
            .map { "- [\($0)](./x/\($0))" }.joined(separator: "\n")))
        // Pink-ish noise through the real render path, so the spectrum shows.
        var noise: [Float] = [], slow: Float = 0, mid: Float = 0
        for _ in 0..<9600 {
            let w = Float.random(in: -1...1)
            slow += (w - slow) * 0.01; mid += (w - mid) * 0.12
            noise += Array(repeating: slow * 1.4 + mid * 0.4 + w * 0.05, count: 2)
        }
        let dsp = store.engine.dsp
        noise.withUnsafeBufferPointer {
            dsp.begin(frames: 9600); dsp.add(strip: 0, $0.baseAddress!, channels: 2, frames: 9600); dsp.finish(frames: 9600)
        }
        return store
    }
}
#endif
