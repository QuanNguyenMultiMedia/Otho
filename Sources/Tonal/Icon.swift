import AppKit
import SwiftUI

/// The icons, as SVG on a field of 24. Round ends and one weight, like the letters of the logo.
enum Icon: String {
    case volume = #"<path d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z"/><path d="M15.5 9.2a4 4 0 0 1 0 5.6"/><path d="M18.3 6.4a8 8 0 0 1 0 11.2"/>"#
    case headphones = #"<path d="M4 16v-3.5a8 8 0 0 1 16 0V16"/><rect x="4" y="14" width="4" height="6" rx="2"/><rect x="16" y="14" width="4" height="6" rx="2"/>"#
    case ear = #"<path d="M6.5 9.5a5.75 5.75 0 0 1 11.5 0c0 4.5-4.5 5-4.5 8.500a3 3 0 0 1-5.800 1"/><path d="M9.800 9.800a2.400 2.400 0 0 1 4.800 0c0 1.900-2.600 1.900-2.600 4"/>"#
    case microphone = #"<rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5.500 11.500a6.500 6.500 0 0 0 13 0"/><path d="M12 18v3"/>"#
    /// Two of the app's own faders.
    case settings = #"<path d="M4 8h7.500M16.500 8H20M4 16h3.500M12.500 16H20"/><circle cx="14" cy="8" r="2.500"/><circle cx="10" cy="16" r="2.500"/>"#
    case heart = #"<path d="M12 19.500C7 16 4 12.800 4 9.300A4.200 4.200 0 0 1 12 7.500a4.200 4.200 0 0 1 8 1.800c0 3.500-3 6.700-8 10.200z"/>"#
    case power = #"<path d="M12 4v7.500"/><path d="M7.200 7a7.500 7.500 0 1 0 9.600 0"/>"#
    case plus = #"<path d="M12 5v14M5 12h14"/>"#
    /// One half with, one half without.
    case compare = #"<circle cx="12" cy="12" r="8"/><path d="M12 4a8 8 0 0 1 0 16z" fill="black"/>"#
    case download = #"<path d="M12 4v11M7.500 10.500 12 15l4.500-4.500M5 20h14"/>"#

    @MainActor private static var drawn: [Icon: NSImage] = [:]

    @MainActor var image: NSImage {
        if let image = Self.drawn[self] { return image }
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="black" stroke-width="1.750" stroke-linecap="round" stroke-linejoin="round">"# + rawValue + "</svg>"
        let image = NSImage(data: Data(svg.utf8)) ?? NSImage()
        image.isTemplate = true
        Self.drawn[self] = image
        return image
    }
}

/// An icon in the colour of the words around it, which say what it means.
struct IconView: View {
    let icon: Icon
    var size: CGFloat = 20

    var body: some View {
        Image(nsImage: icon.image).resizable().renderingMode(.template).frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// A word with its icon before it.
struct IconWord: View {
    let icon: Icon
    let word: String

    init(_ icon: Icon, _ word: String) { self.icon = icon; self.word = word }

    var body: some View {
        HStack(spacing: 6) { IconView(icon: icon, size: 16); Text(word) }.accessibilityElement(children: .combine)
    }
}
