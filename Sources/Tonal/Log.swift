import Foundation
import os

/// Writes every event to the unified log (subsystem com.quan.tonal) and to ~/Library/Logs/Tonal/tonal.log.
/// Never call from the audio thread; the IOProc reports through DSP counters that `Store` logs once a second.
enum Log {
    private static let logger = Logger(subsystem: "com.quan.tonal", category: "tonal")
    private static let queue = DispatchQueue(label: "tonal.log")
    static let fileURL: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Tonal")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("tonal.log")
    }()
    private static let stamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func info(_ message: String) { write("INFO", message); logger.info("\(message, privacy: .public)") }
    static func warn(_ message: String) { write("WARN", message); logger.warning("\(message, privacy: .public)") }
    static func error(_ message: String) { write("ERROR", message); logger.error("\(message, privacy: .public)") }

    private static func write(_ level: String, _ message: String) {
        let line = "\(stamp.string(from: Date())) [\(getpid())] \(level) \(message)\n"
        queue.async {
            rotateIfNeeded()
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                // The older calls raise an exception on a full disk, which ends the app.
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: fileURL)
            }
        }
    }

    /// Keeps one 5 MB previous file.
    private static func rotateIfNeeded() {
        let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? 0
        guard size > 5_000_000 else { return }
        let old = fileURL.appendingPathExtension("1")
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: fileURL, to: old)
    }

    /// Blocks until queued lines are on disk (before exit).
    static func flush() { queue.sync {} }
}
