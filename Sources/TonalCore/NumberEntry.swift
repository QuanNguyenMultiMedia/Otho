import Foundation

/// Reads a typed number whichever decimal sign the reader's Mac uses: "1.5" and "1,5" are the same Q.
public enum NumberEntry {
    /// - Parameter grouped: a sign followed by exactly three digits separates thousands ("4.472" Hz).
    public static func parse(_ text: String, grouped: Bool = false) -> Double? {
        var s = text.lowercased().replacingOccurrences(of: "−", with: "-").filter { !$0.isWhitespace }
        for unit in ["hz", "db"] where s.hasSuffix(unit) { s.removeLast(2) }
        let thousands = s.hasSuffix("k")
        if thousands { s.removeLast() }
        let signs = s.indices.filter { s[$0] == "." || s[$0] == "," }
        if let last = signs.last {
            let decimals = s.distance(from: last, to: s.endIndex) - 1
            let isDecimal = !(grouped && !thousands && decimals == 3) && (signs.count == 1 || s[signs[0]] != s[last])
            s = String(s.indices.compactMap { i in signs.contains(i) ? (isDecimal && i == last ? "." : nil) : s[i] })
        }
        guard let value = Double(s), value.isFinite else { return nil }
        return thousands ? value * 1000 : value
    }
}
