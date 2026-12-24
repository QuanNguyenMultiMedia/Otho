import AppKit

enum Donations {
    private static let page = URL(string: "https://ko-fi.com/quannguyen9003")!

    @MainActor static func open() { NSWorkspace.shared.open(page) }
}
