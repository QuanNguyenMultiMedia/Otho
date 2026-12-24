import SwiftUI
import TonalCore

/// Downloads AutoEQ's model list once, keeps it on disk and refreshes it monthly. Only a picked model's profile
/// is ever requested; search runs on the Mac.
@MainActor
final class CatalogLoader: ObservableObject {
    @Published private(set) var catalog: HeadphoneCatalog?
    @Published private(set) var failure: String?
    private var loading = false

    private static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Tonal/headphones.md")
    private static let maxAge: TimeInterval = 30 * 24 * 3600

    func load() async {
        guard catalog == nil, !loading else { return }
        loading = true
        defer { loading = false }
        failure = nil
        let saved = try? String(contentsOf: Self.file, encoding: .utf8)
        let written = (try? FileManager.default.attributesOfItem(atPath: Self.file.path)[.modificationDate]) as? Date
        if let saved, let written, Date().timeIntervalSince(written) < Self.maxAge { show(await Self.parse(saved)); return }
        do {
            let text = try await Self.fetch(HeadphoneCatalog.indexURL)
            let parsed = await Self.parse(text)
            guard !parsed.headphones.isEmpty else { throw URLError(.cannotParseResponse) }
            try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: Self.file, atomically: true, encoding: .utf8)
            show(parsed)
        } catch {
            // An old list beats none.
            if let saved { show(await Self.parse(saved)) } else { withAnimation(Motion.reveal) { failure = error.localizedDescription } }
        }
    }

    private func show(_ list: HeadphoneCatalog) { withAnimation(Motion.reveal) { catalog = list } }

    func profile(for headphone: Headphone) async throws -> Preset {
        guard let url = headphone.profileURL else { throw URLError(.badURL) }
        guard let p = Preset.parseAutoEQ(try await Self.fetch(url), name: headphone.name) else { throw URLError(.cannotParseResponse) }
        return p
    }

    #if DEBUG
    func use(_ fixture: HeadphoneCatalog) { catalog = fixture }
    #endif

    private nonisolated static func parse(_ text: String) async -> HeadphoneCatalog { HeadphoneCatalog(markdown: text) }

    private nonisolated static func fetch(_ url: URL) async throws -> String {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let text = String(data: data, encoding: .utf8) else {
            throw URLError(.badServerResponse)
        }
        return text
    }
}
