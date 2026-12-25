import CoreAudio
import Foundation

/// The driver behind Otho Microphone: putting it in, taking it out, and telling it that Otho is well.
enum MicDriver {
    static let microphoneUID = "com.quan.tonal.microphone"
    static let feedUID = "com.quan.tonal.microphone.feed"
    private static let name = "OthoMicrophone.driver"
    private static var installed: URL { URL(fileURLWithPath: "/Library/Audio/Plug-Ins/HAL/\(name)") }
    private static var bundled: URL? { Bundle.main.url(forResource: "OthoMicrophone", withExtension: "driver") }

    static var feed: AudioObjectID? { CA.device(uid: feedUID) }
    static var microphone: AudioObjectID? { CA.device(uid: microphoneUID) }
    /// Otho brought a newer one than the Mac has.
    static var isOutdated: Bool { bundled.flatMap(version).map { $0 > version(installed) ?? .max } ?? false }

    private static func version(_ url: URL) -> Int? {
        let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
        return (info?["CFBundleVersion"] as? String).flatMap { Int($0) }
    }

    enum Failure: Error { case cancelled, failed(String) }

    /// macOS asks for the password itself. The audio server restarts, which stops all sound for a moment.
    static func install() async throws {
        guard let bundled else { throw Failure.failed("The driver is missing from this copy of Otho.") }
        try await runAsAdmin("""
            on run argv
            do shell script "rm -rf " & quoted form of item 2 of argv & " && /usr/bin/ditto --noqtn " & quoted form of item 1 of argv & " " & quoted form of item 2 of argv & " && /usr/sbin/chown -R root:wheel " & quoted form of item 2 of argv & " && /usr/bin/killall coreaudiod" with prompt "Otho wants to add a microphone to this Mac." with administrator privileges
            end run
            """, [bundled.path, installed.path])
    }

    static func remove() async throws {
        try await runAsAdmin("""
            on run argv
            do shell script "rm -rf " & quoted form of item 1 of argv & " && /usr/bin/killall coreaudiod" with prompt "Otho wants to remove its microphone from this Mac." with administrator privileges
            end run
            """, [installed.path])
    }

    private static func runAsAdmin(_ script: String, _ arguments: [String]) async throws {
        let process = Process(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script] + arguments
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { p in
                guard p.terminationStatus != 0 else { done.resume(); return }
                let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                // -128: the person pressed Cancel.
                done.resume(throwing: text.contains("-128") ? Failure.cancelled : Failure.failed(text))
            }
            do { try process.run() } catch { process.terminationHandler = nil; done.resume(throwing: error) }
        }
    }

    // MARK: Signs of life

    private static let property: AudioObjectPropertySelector = 0x7265_6479  // 'redy'

    /// The driver shows Otho Microphone only while this comes every second. Zero takes it away at once.
    static func sign(_ number: Int32, to feed: AudioObjectID) {
        CA.set(feed, property, "\(number)" as CFString)
    }
}

/// Signs once a second on a thread of its own, so a busy panel doesn't take the microphone away.
final class LifeSign: @unchecked Sendable {
    private let queue = DispatchQueue(label: "tonal.microphone.sign", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var number: Int32 = 0
    private var feed: AudioObjectID?

    /// - Parameter number: zero while Otho can't give a voice.
    func set(_ number: Int32, feed: AudioObjectID?) {
        queue.async { [self] in
            guard number != self.number || feed != self.feed else { return }
            self.number = number
            self.feed = feed
            timer?.cancel()
            timer = nil
            guard let feed else { return }
            MicDriver.sign(number, to: feed)
            guard number != 0 else { return }
            let new = DispatchSource.makeTimerSource(queue: queue)
            new.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(100))
            new.setEventHandler { MicDriver.sign(number, to: feed) }
            new.resume()
            timer = new
        }
    }

    /// Waits a moment for the driver to hear it.
    func leave() {
        set(0, feed: feed)
        let done = DispatchSemaphore(value: 0)
        queue.async { done.signal() }
        _ = done.wait(timeout: .now() + 0.5)
    }
}
