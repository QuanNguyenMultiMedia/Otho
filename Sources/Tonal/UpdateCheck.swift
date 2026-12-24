import Foundation
import TonalCore

/// Asks GitHub for the latest release at launch and once a day after that.
enum UpdateCheck {
    static let page = URL(string: "https://github.com/QuanNguyenMultiMedia/Tonal/releases/latest")!
    private static let api = URL(string: "https://api.github.com/repos/QuanNguyenMultiMedia/Tonal/releases/latest")!

    private struct Release: Decodable { let tag_name: String }

    /// The newer version's number, or nil.
    static func newerVersion() async -> String? {
        guard let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              let (data, _) = try? await URLSession.shared.data(from: api),
              let tag = try? JSONDecoder().decode(Release.self, from: data).tag_name,
              Version.isNewer(tag, than: current) else { return nil }
        return String(tag.drop { $0 == "v" })
    }
}
