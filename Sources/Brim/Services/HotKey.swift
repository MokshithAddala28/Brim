import Carbon.HIToolbox

/// The keyboard shortcut that opens the command bar from any app. Registered with macOS itself,
/// so Brim needs no permission for it and never sees any other key.
final class HotKey {
    enum Choice: String, CaseIterable, Identifiable {
        case off = "Off", b = "⌃⌥B", space = "⌃⌥Space", shiftSpace = "⇧⌥Space", commandB = "⌥⌘B"
        var id: String { rawValue }
        fileprivate var key: (code: Int, modifiers: Int)? {
            switch self {
            case .off: return nil
            case .b: return (kVK_ANSI_B, controlKey | optionKey)
            case .space: return (kVK_Space, controlKey | optionKey)
            case .shiftSpace: return (kVK_Space, shiftKey | optionKey)
            case .commandB: return (kVK_ANSI_B, cmdKey | optionKey)
            }
        }
    }

    /// The handler is a plain C function and can't carry a reference.
    private static var pressed: () -> Void = {}
    private static var isListening = false
    private var key: EventHotKeyRef?

    init(_ pressed: @escaping () -> Void) { Self.pressed = pressed }

    /// False if another app already has it.
    @discardableResult
    func set(_ choice: Choice) -> Bool {
        if let key { UnregisterEventHotKey(key) }
        key = nil
        guard let k = choice.key else { return true }
        if !Self.isListening {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { HotKey.pressed() }
                return noErr
            }, 1, &kind, nil, nil)
            Self.isListening = true
        }
        let id = EventHotKeyID(signature: OSType(0x4252_494D), id: 1) // "BRIM"
        return RegisterEventHotKey(UInt32(k.code), UInt32(k.modifiers), id, GetApplicationEventTarget(), 0, &key) == noErr
    }
}
