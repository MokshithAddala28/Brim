import Foundation
import OpenDirectory
import Security

// Adapted from FakeID for Mac (MIT, see THIRD_PARTY.md).

/// Brim's two keychain items. They're in the login keychain, readable only by Brim, and never
/// synced, logged or sent anywhere.
enum Secret: String, CaseIterable {
    /// Encrypts the saved face.
    case faceKey = "face-key"
    /// The Mac's password. Only there while unlocking with your face is on.
    case password = "login-password"

    enum Failure: Error { case needsPermission, other(OSStatus) }

    private var service: String { (self == .faceKey ? "Brim face key" : "Brim unlock password") + (SelfTest.isActive ? " (selftest)" : "") }
    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: rawValue]
    }
    private static let lock = NSLock()

    /// nil if there is none. Unless `interactive`, macOS is never allowed to show a dialog; if it
    /// would need one (after some updates), this throws `.needsPermission`.
    func read(interactive: Bool) throws -> Data? {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var before: DarwinBoolean = true
        SecKeychainGetUserInteractionAllowed(&before)
        SecKeychainSetUserInteractionAllowed(interactive)
        defer { SecKeychainSetUserInteractionAllowed(before.boolValue) }
        var out: CFTypeRef?
        var q = query
        q[kSecReturnData] = true
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        switch status {
        case errSecSuccess: return out as? Data
        case errSecItemNotFound: return nil
        case errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled: throw Failure.needsPermission
        default: throw Failure.other(status)
        }
    }

    /// Replaces the item and makes it readable by this build.
    func store(_ data: Data) throws {
        delete()
        var q = query
        q[kSecValueData] = data
        q[kSecAttrLabel] = self == .faceKey ? "Brim face data" : "Brim face unlock"
        q[kSecAttrSynchronizable] = false
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure.other(status) }
    }

    /// Doesn't open it, so macOS never asks.
    var exists: Bool { SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess }

    func delete() {
        let status = SecItemDelete(query as CFDictionary)
        guard status != errSecSuccess, status != errSecItemNotFound else { return }
        // macOS may not let one build remove what another one saved; its own tool can.
        UpdateChecker.run("/usr/bin/security", ["delete-generic-password", "-s", service, "-a", rawValue])
    }
}

enum MacPassword {
    /// Asks macOS whether this is the current user's password. Takes a moment; not on the main thread.
    static func isCorrect(_ password: String) -> Bool {
        guard !password.isEmpty,
              let node = try? ODNode(session: ODSession.default(), type: ODNodeType(kODNodeTypeAuthentication)),
              let user = try? node.record(withRecordType: kODRecordTypeUsers, name: NSUserName(), attributes: nil) else { return false }
        return (try? user.verifyPassword(password)) != nil
    }
}
