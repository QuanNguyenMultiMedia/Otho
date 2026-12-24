import AppKit
import ServiceManagement

/// Something that went wrong, with the page of System Settings that puts it right when there is one.
struct Problem: Equatable, ExpressibleByStringInterpolation {
    let text: String
    var page: SettingsPage?

    init(_ text: String, page: SettingsPage? = nil) {
        self.text = text
        self.page = page
    }

    init(stringLiteral text: String) { self.init(text) }
}

/// The pages of System Settings where Otho can be allowed something.
enum SettingsPage {
    case systemAudio, loginItems

    func open() {
        switch self {
        case .systemAudio: NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
        case .loginItems: SMAppService.openSystemSettingsLoginItems()
        }
    }
}
