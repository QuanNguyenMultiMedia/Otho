import Foundation

public enum ShortcutAction: String, Codable, CaseIterable, CodingKeyRepresentable, Sendable {
    case toggle, nextPreset, original
}

/// A global key combination: a virtual key code, Carbon modifier flags and how to show it.
public struct Shortcut: Codable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32
    public var label: String
    public init(keyCode: UInt32, modifiers: UInt32, label: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
    }
}

public enum Version {
    /// Whether release tag `tag` ("v1.10") is newer than `current` ("1.9").
    public static func isNewer(_ tag: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int]? {
            let p = s.drop { $0 == "v" }.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            return p.contains(nil) || p.isEmpty ? nil : p.compactMap { $0 }
        }
        guard var a = parts(tag), var b = parts(current) else { return false }
        while a.count < b.count { a.append(0) }
        while b.count < a.count { b.append(0) }
        return b.lexicographicallyPrecedes(a)
    }
}
