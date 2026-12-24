import AppKit
import SwiftUI

extension Color {
    /// Curves and "on" marks. Not the system accent: with the Graphite accent that is grey on grey.
    static let mark = Color.blue
}

/// Sizes the menu bar window to its content. `MenuBarExtra` grows its window but never shrinks it, which leaves the
/// content floating in the middle after a section closes. Content taller than the screen scrolls.
struct PanelFrame<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var contentHeight: CGFloat?
    @State private var window: NSWindow?

    private var room: CGFloat { (window?.screen ?? NSScreen.main)?.visibleFrame.height ?? .infinity }
    private var height: CGFloat? { contentHeight.map { min($0, room) } }

    var body: some View {
        ScrollView(.vertical) {
            content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: height)
        .background(Color(nsColor: .windowBackgroundColor))
        .background(WindowReader(window: $window))
        .onChange(of: height) { fit() }
        .onChange(of: window) { fit() }
    }

    /// The top edge stays under the menu bar.
    private func fit() {
        guard let window, let height, window.frame.height != height else { return }
        var frame = window.frame
        frame.origin.y = frame.maxY - height
        frame.size.height = height
        window.setFrame(frame, display: true)
    }
}

private struct WindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    final class Probe: NSView {
        var onMove: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() { let w = window; DispatchQueue.main.async { [onMove] in onMove?(w) } }
    }

    func makeNSView(context: Context) -> Probe {
        let v = Probe()
        v.onMove = { window = $0 }
        return v
    }

    func updateNSView(_ view: Probe, context: Context) {}
}
