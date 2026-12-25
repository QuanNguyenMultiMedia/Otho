import AppKit
import Combine
import SwiftUI

/// The menu bar icon and the panel under it. SwiftUI's `MenuBarExtra` answers only to the mouse: VoiceOver, and opening
/// the app again when the notch hides the icon, couldn't bring its panel up.
@MainActor
final class StatusPanel: NSObject, NSWindowDelegate {
    private let store: Store
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var panel: Panel?
    private var hasOpened = false
    private var clicks: Any?
    private var standing: AnyCancellable?

    final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        var dismiss: () -> Void = {}
        #if DEBUG
        /// Filmed off the screen it takes clicks as if it were in front, and leaves the keyboard where it is.
        var isFilmed = false
        override var isKeyWindow: Bool { isFilmed || super.isKeyWindow }
        #endif
        override func cancelOperation(_ sender: Any?) { dismiss() }
    }

    /// Measures from its top edge, so what it holds stays there when its height changes.
    private final class TopDown: NSView {
        override var isFlipped: Bool { true }
    }

    init(store: Store) {
        self.store = store
        super.init()
        guard let button = item.button else { return }
        button.image = Self.icon
        button.target = self
        button.action = #selector(toggle)
        button.sendAction(on: .leftMouseDown)
        // Told before the change, so it is read a moment later.
        standing = store.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.showStanding() }
        showStanding()
    }

    /// Greyed while Otho isn't in the sound because something failed.
    private func showStanding() {
        guard let button = item.button, button.appearsDisabled != store.isAside else { return }
        button.appearsDisabled = store.isAside
        button.toolTip = store.isAside ? "Otho isn't running your sound" : nil
        button.setAccessibilityHelp(button.toolTip)
    }

    /// The head in one ink, its lines cut out and heavier than the logo's to hold at this size.
    static let icon: NSImage = {
        // The head is 432 by 412; the rest is air, so no edge is cut.
        let height: CGFloat = 18, scale = height / 432
        let image = NSImage(size: NSSize(width: 452 * scale, height: height), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.translateBy(x: rect.midX - 11 * scale, y: rect.midY)
            ctx.scaleBy(x: scale, y: scale)
            ctx.addPath(Face.head.cgPath)
            ctx.fillPath()
            ctx.setBlendMode(.clear)
            ctx.addPath(Face.bud.cgPath)
            ctx.fillPath()
            ctx.setLineWidth(FaceShape.line * 1.8)
            ctx.setLineCap(.round)
            ctx.addPath(Face.curve(FaceShape.eye).cgPath)
            ctx.addPath(Face.curve(FaceShape.smile).cgPath)
            ctx.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Otho"
        return image
    }()

    @objc private func toggle() { panel == nil ? open() : close() }

    func open() {
        guard panel == nil else { panel?.makeKeyAndOrderFront(nil); return }
        guard let icon = item.button?.window, let screen = icon.screen ?? NSScreen.main else { return }
        let room = screen.visibleFrame
        store.panelOpened()

        // Just after launch macOS may not have placed the icon yet: open at the menu bar's right end then.
        let isPlaced = icon.frame.minY > room.midY && icon.frame.maxY <= screen.frame.maxY
        let top = isPlaced ? min(icon.frame.minY, room.maxY) : room.maxY
        let left = isPlaced ? icon.frame.minX : room.maxX
        let panel = Self.makePanel(store: store, left: left, top: top, room: room, content: PanelView(isFirst: !hasOpened))
        hasOpened = true
        panel.dismiss = { [weak self] in self?.close() }
        panel.delegate = self
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
        // After the click that opened it, which would clear the highlight.
        DispatchQueue.main.async { [weak self] in self?.item.button?.highlight(self?.panel != nil) }
        clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            // The file dialogs run in another process.
            if NSApp.modalWindow == nil { self?.close() }
        }
    }

    /// The panel with its top left corner at a place, inside `room`.
    static func makePanel(store: Store, left: CGFloat, top: CGFloat, room: NSRect, content: PanelView? = nil) -> Panel {
        let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let frame = PanelFrame(room: top - room.minY) { [weak panel] size in
            guard let panel else { return }
            // Under the icon, its top edge staying put; moved in when the screen ends first.
            let x = max(min(left, room.maxX - size.width), room.minX)
            panel.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), display: true)
        } content: {
            content ?? PanelView()
        }
        let host = NSHostingView(rootView: frame.environmentObject(store))
        host.sizingOptions = []
        // As tall as it can ever be and held by its top edge: the window only uncovers it, so nothing in it is laid out again
        // while the window moves. Laid out at every step it came a frame late, and the panel shook.
        host.frame = NSRect(x: 0, y: 0, width: Look.width, height: top - room.minY)
        host.autoresizingMask = []
        let window = TopDown()
        window.wantsLayer = true
        window.layer?.cornerRadius = Look.radius
        window.layer?.cornerCurve = .continuous
        window.layer?.masksToBounds = true
        window.addSubview(host)
        panel.contentView = window
        panel.title = "Otho"
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        host.layoutSubtreeIfNeeded()
        return panel
    }

    func windowDidResignKey(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            if NSApp.modalWindow == nil, NSApp.keyWindow == nil { self?.close() }
        }
    }

    /// Like a menu, it is there at once and fades when it goes.
    private func close() {
        guard let panel else { return }
        self.panel = nil
        clicks.map(NSEvent.removeMonitor)
        clicks = nil
        item.button?.highlight(false)
        store.panelClosed()
        panel.delegate = nil
        panel.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                // Nothing in the panel draws or listens while it is closed.
                panel.contentView = nil
                panel.close()
            }
        }
    }
}

/// The panel's content at its own height, scrolling when the screen is shorter.
private struct PanelFrame<Content: View>: View {
    let room: CGFloat
    let onSize: (CGSize) -> Void
    @ViewBuilder let content: Content
    @State private var size: CGSize?

    var body: some View {
        ScrollView(.vertical) {
            content.onGeometryChange(for: CGSize.self) { $0.size } action: { new in
                // On the same clock as what moves inside, so the window's lower edge keeps to it even when it is changed halfway.
                // It is told a moment late: growing, it goes ahead, so nothing is cut.
                withAnimation(size.map { $0.height < new.height ? Motion.lead : Motion.reveal } ?? nil) { size = CGSize(width: new.width, height: min(new.height, room)) }
            }
            // The welcome is one pane wide.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators((size?.height ?? 0) < room ? .never : .automatic)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(alignment: .leading) { PanelGround() }
        .modifier(Edge(size: size ?? .zero, onSize: onSize))
    }
}

/// Tells the window its size at every step of the way.
private struct Edge: ViewModifier, Animatable {
    var size: CGSize
    let onSize: (CGSize) -> Void
    var animatableData: CGSize.AnimatableData { get { size.animatableData } set { size.animatableData = newValue } }

    func body(content: Content) -> some View {
        content.onChange(of: size) { onSize(CGSize(width: size.width, height: size.height.rounded(.up))) }
    }
}
