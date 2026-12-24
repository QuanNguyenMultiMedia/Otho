import AppKit

enum Donations {
    private static let page = URL(string: "https://github.com/sponsors/QuanNguyenMultiMedia")!

    @MainActor static func open() { NSWorkspace.shared.open(page) }
}
