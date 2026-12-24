import AppKit
import Carbon.HIToolbox
import TonalCore

/// System-wide shortcuts through Carbon hot keys, which need no accessibility permission.
@MainActor
final class Hotkeys {
    /// Called with `true` on press and `false` on release.
    var onKey: ((ShortcutAction, Bool) -> Void)?
    private var registered: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private static let signature: OSType = 0x546F_6E6C  // "Tonl"

    /// Replaces every registered shortcut. Returns the ones another app already holds.
    func register(_ shortcuts: [ShortcutAction: Shortcut]) -> [ShortcutAction] {
        registered.forEach { UnregisterEventHotKey($0) }
        registered = []
        installHandler()
        return ShortcutAction.allCases.enumerated().compactMap { index, action in
            guard let s = shortcuts[action] else { return nil }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(index))
            guard RegisterEventHotKey(s.keyCode, s.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref else { return action }
            registered.append(ref)
            return nil
        }
    }

    private func installHandler() {
        guard handler == nil else { return }
        let types = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            guard let event, let context,
                  GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  Int(id.id) < ShortcutAction.allCases.count else { return OSStatus(eventNotHandledErr) }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            // Carbon delivers hot keys on the main thread.
            MainActor.assumeIsolated {
                Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue().onKey?(ShortcutAction.allCases[Int(id.id)], pressed)
            }
            return noErr
        }, types.count, types, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}

extension Shortcut {
    /// The combination in a key press, or nil when it would take a plain key away from every app.
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags
        let named = Self.names[Int(event.keyCode)]
        let isFunctionKey = named?.hasPrefix("F") == true
        guard isFunctionKey || !flags.isDisjoint(with: [.command, .control, .option]) else { return nil }
        var modifiers = 0, label = ""
        for (flag, carbon, symbol) in [(NSEvent.ModifierFlags.control, controlKey, "⌃"), (.option, optionKey, "⌥"),
                                       (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")] where flags.contains(flag) {
            modifiers |= carbon
            label += symbol
        }
        guard let key = named ?? event.characters(byApplyingModifiers: [])?.uppercased(), !key.isEmpty else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(modifiers), label: label + key)
    }

    private static let names: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9",
        kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]
}
