import Foundation

/// One entry of AutoEQ's recommended results (github.com/jaakkopasanen/AutoEq, MIT).
public struct Headphone: Hashable, Identifiable, Sendable {
    public var id: String { path }
    public let name: String
    let path: String

    static let base = "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/"

    public var profileURL: URL? {
        let folder = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
        guard let plain = folder.removingPercentEncoding,
              let encoded = "\(plain)/\(name) ParametricEQ.txt".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
        else { return nil }
        return URL(string: Self.base + encoded)
    }
}

public struct HeadphoneCatalog: Sendable {
    public static let indexURL = URL(string: Headphone.base + "README.md")!
    public let headphones: [Headphone]
    private let keys: [String]

    /// Entries look like `- [Name](./source/type/Name)`; names and paths may contain brackets.
    public init(markdown: String) {
        headphones = markdown.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.hasPrefix("- ["), let split = line.range(of: "](./"), let end = line.lastIndex(of: ")"),
                  split.upperBound < end else { return nil }
            return Headphone(name: String(line[line.index(line.startIndex, offsetBy: 3)..<split.lowerBound]),
                             path: "./" + line[split.upperBound..<end])
        }
        keys = headphones.map { Self.key($0.name) }
    }

    private static func key(_ s: String) -> String {
        String(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .map { $0.isLetter || $0.isNumber ? $0 : " " })
    }

    /// Models holding every word of `query`, spaces aside, closest (shortest) names first.
    public func search(_ query: String, limit: Int) -> [Headphone] {
        let words = Self.key(query).split(separator: " ")
        guard !words.isEmpty else { return [] }
        let joined = words.joined()  // "hd650" finds "HD 650"
        return zip(headphones, keys)
            .filter { _, key in words.allSatisfy { key.contains($0) } || key.filter { $0 != " " }.contains(joined) }
            .map(\.0)
            .sorted { ($0.name.count, $0.name) < ($1.name.count, $1.name) }
            .prefix(limit).map { $0 }
    }
}
