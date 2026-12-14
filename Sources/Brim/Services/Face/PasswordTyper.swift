import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// Types the password into the lock screen, the way a keyboard would. macOS has no other way
/// for an app to unlock the Mac.
///
/// Every single key is preceded by a check that the Mac is still locked, so that no part of the
/// password can end up in an app if the Mac is unlocked some other way in the same moment.
struct PasswordTyper {
    enum Outcome: Equatable { case typed, notLocked, notProtected, failed }

    /// The real Mac, or a pretend one in tests.
    struct Mac {
        var isLocked: () -> Bool
        /// macOS is shielding what's typed from other apps.
        var isProtected: () -> Bool
        var press: (_ key: CGKeyCode, _ flags: CGEventFlags, _ text: String?) -> Bool
        var wait: (TimeInterval) -> Void
    }

    let mac: Mac

    /// How long the password field takes to come up.
    static let fieldDelay: TimeInterval = 0.4

    /// Space brings up the password field. Nothing secret, so this may happen while Brim is still
    /// making sure it's you.
    @discardableResult func showField() -> Bool { mac.isLocked() && mac.press(CGKeyCode(kVK_Space), [], nil) }

    /// Empties the field. These keys are the same on every layout.
    @discardableResult func clear() -> Outcome? {
        for key in [kVK_RightArrow, kVK_Delete] {
            guard mac.isLocked() else { return .notLocked }
            guard mac.press(CGKeyCode(key), .maskCommand, nil) else { return .failed }
            mac.wait(0.01)
        }
        return nil
    }

    /// `fieldAge`: how long ago `showField` was called, if it was. `careful`: take more time,
    /// after a password was refused, in case a key got lost.
    func type(_ password: String, fieldAge: TimeInterval? = nil, careful: Bool = false) -> Outcome {
        guard !password.isEmpty else { return .failed }
        guard mac.isLocked() else { return .notLocked }
        if let fieldAge, !careful {
            if fieldAge < Self.fieldDelay { mac.wait(Self.fieldDelay - max(0, fieldAge)) }
        } else {
            guard showField() else { return .failed }
            mac.wait(Self.fieldDelay)
        }
        if let problem = clear() { return problem }
        mac.wait(careful ? 0.05 : 0.015)
        // The field can take a moment longer after the screen wakes.
        var waited = 0.0
        while !mac.isProtected(), mac.isLocked(), waited < 1.5 { mac.wait(0.01); waited += 0.01 }
        for character in password {
            guard mac.isLocked() else { return .notLocked }
            guard mac.isProtected() else { return .notProtected }
            guard mac.press(CGKeyCode(kVK_ANSI_A), [], String(character)) else { return .failed }
            mac.wait(careful ? 0.012 : 0.005)
        }
        mac.wait(careful ? 0.04 : 0.015)
        guard mac.isLocked() else { return .notLocked }
        return mac.press(CGKeyCode(kVK_Return), [], nil) ? .typed : .failed
    }

    /// The real keyboard. Never used in self-tests.
    static func real() -> PasswordTyper? {
        guard !SelfTest.isActive, let source = CGEventSource(stateID: .hidSystemState) else { return nil }
        return PasswordTyper(mac: Mac(
            isLocked: { LockState.isLocked },
            isProtected: { IsSecureEventInputEnabled() },
            press: { key, flags, text in
                guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return false }
                for e in [down, up] {
                    e.flags = flags // explicit, so a key held down elsewhere doesn't leak in
                    if let text {
                        let units = Array(text.utf16)
                        e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    }
                    e.post(tap: .cghidEventTap)
                }
                return true
            },
            wait: { usleep(useconds_t($0 * 1_000_000)) }))
    }
}

/// When face unlock must step back and leave it to the person. Saved, so restarting Brim
/// doesn't reset it.
struct UnlockPolicy: Codable, Equatable {
    static let maxWrongPasswords = 2
    /// Like with Touch ID, you have to unlock the Mac yourself now and then.
    static let trustHours = 48.0

    private(set) var wrongPasswords = 0
    private(set) var lastByHand: Date?

    /// The saved password was refused twice, so it has probably changed.
    var needsNewPassword: Bool { wrongPasswords >= Self.maxWrongPasswords }

    func isTrusted(at now: Date) -> Bool {
        guard let last = lastByHand else { return false }
        let age = now.timeIntervalSince(last)
        return age >= -60 && age < Self.trustHours * 3600
    }

    func mayUnlock(at now: Date) -> Bool { !needsNewPassword && isTrusted(at: now) }

    mutating func unlockedByHand(at now: Date) { lastByHand = now }
    mutating func unlockedByFace() { wrongPasswords = 0 }
    mutating func passwordRefused() { wrongPasswords += 1 }
    mutating func passwordSaved(at now: Date) { wrongPasswords = 0; lastByHand = now }
}
