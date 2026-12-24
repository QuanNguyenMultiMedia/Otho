import Foundation

/// The system-audio permission. Core Audio doesn't report it: without it a tap starts normally, mutes the apps and
/// delivers silence, so the whole Mac goes quiet. Only the TCC framework knows, and it has no public interface.
enum CapturePermission {
    enum Status { case granted, denied, unasked }

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
    private static let service = "kTCCServiceAudioCapture" as CFString

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW),
              let found = dlsym(library, name) else { return nil }
        return unsafeBitCast(found, to: type)
    }
    private static let preflight = symbol("TCCAccessPreflight", as: Preflight.self)
    private static let ask = symbol("TCCAccessRequest", as: Request.self)

    /// Granted when a future macOS hides the check: Core Audio then asks by itself.
    static var status: Status {
        guard let preflight, ask != nil else { return .granted }
        switch preflight(service, nil) {
        case 0: return .granted
        case 1: return .denied
        default: return .unasked
        }
    }

    /// Shows macOS's own question. `then` runs once it is answered.
    static func request(then: @escaping @MainActor @Sendable () -> Void) {
        ask?(service, nil) {
            Log.info("audio permission answered: \($0)")
            Task { @MainActor in then() }
        }
    }

    static let settingsPage = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!
}
