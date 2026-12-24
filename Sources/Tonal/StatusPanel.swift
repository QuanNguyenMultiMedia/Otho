import AppKit
import SwiftUI

/// The menu bar icon and the panel under it. SwiftUI's `MenuBarExtra` answers only to the mouse: VoiceOver, and opening
/// the app again when the notch hides the icon, couldn't bring its panel up.
@MainActor
final class StatusPanel: NSObject, NSWindowDelegate {
    private let store: Store
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var panel: NSPanel?
    private var clicks: Any?

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { close() }
    }

    init(store: Store) {
        self.store = store
        super.init()
        guard let button = item.button else { return }
        button.image = Self.icon
        button.target = self
        button.action = #selector(toggle)
        button.sendAction(on: .leftMouseDown)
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

    @objc private func toggle() { panel == nil ? open() : panel?.close() }

    func open() {
        guard panel == nil else { panel?.makeKeyAndOrderFront(nil); return }
        guard let icon = item.button?.window, let screen = icon.screen ?? NSScreen.main else { return }
        let room = screen.visibleFrame
        store.panelOpened()

        let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Just after launch macOS may not have placed the icon yet: open at the menu bar's right end then.
        let isPlaced = icon.frame.minY > room.midY && icon.frame.maxY <= screen.frame.maxY
        let top = isPlaced ? min(icon.frame.minY, room.maxY) : room.maxY
        let left = isPlaced ? icon.frame.minX : room.maxX
        let content = PanelFrame(room: top - room.minY) { [weak panel] size in
            guard let panel else { return }
            // Under the icon, its top edge staying put; moved in when the screen ends first.
            let x = max(min(left, room.maxX - size.width), room.minX)
            panel.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), display: true)
        } content: {
            PanelView()
        }
        let host = NSHostingView(rootView: content.environmentObject(store))
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.cornerRadius = Look.radius
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        panel.contentView = host
        panel.title = "Otho"
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        self.panel = panel
        host.layoutSubtreeIfNeeded()
        panel.makeKeyAndOrderFront(nil)
        // After the click that opened it, which would clear the highlight.
        DispatchQueue.main.async { [weak self] in self?.item.button?.highlight(self?.panel != nil) }
        clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            // The file dialogs run in another process.
            if NSApp.modalWindow == nil { self?.panel?.close() }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            if NSApp.modalWindow == nil, NSApp.keyWindow == nil { self?.panel?.close() }
        }
    }

    func windowWillClose(_ notification: Notification) {
        clicks.map(NSEvent.removeMonitor)
        clicks = nil
        // Nothing in the panel draws or listens while it is closed.
        panel?.contentView = nil
        panel = nil
        item.button?.highlight(false)
        store.panelClosed()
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
            content.onGeometryChange(for: CGSize.self) { $0.size } action: { size = CGSize(width: $0.width, height: min($0.height, room)) }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.ground)
        .onChange(of: size) { if let size { onSize(size) } }
    }
}
