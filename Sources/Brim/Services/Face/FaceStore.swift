import CryptoKit
import Foundation
import LocalAuthentication
import Security

// Adapted from FakeID for Mac (MIT, see THIRD_PARTY.md).

/// What Brim remembers of a face: lists of numbers, never pictures.
struct FaceProfile: Codable, Equatable {
    var modelID: String
    var created: Date
    var vectors: [[Float]]

    func similarity(to v: [Float]) -> Float { vectors.map { FaceVector.similarity($0, v) }.max() ?? -1 }
}

/// The key that encrypts the face file. It's in the login keychain, readable only by Brim.
enum FaceKey {
    enum Failure: Error { case needsPermission, other(OSStatus) }

    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: SelfTest.isActive ? "Brim face key (selftest)" : "Brim face key", kSecAttrAccount: "face-key"]
    }
    private static let lock = NSLock()

    /// nil if there is no key. Unless `interactive`, macOS is never allowed to show a dialog;
    /// if it would need one (after some updates), this throws `.needsPermission`.
    static func read(interactive: Bool) throws -> SymmetricKey? {
        lock.lock(); defer { lock.unlock() }
        var before: DarwinBoolean = true
        SecKeychainGetUserInteractionAllowed(&before)
        SecKeychainSetUserInteractionAllowed(interactive)
        defer { SecKeychainSetUserInteractionAllowed(before.boolValue) }
        var out: CFTypeRef?
        var q = query
        q[kSecReturnData] = true
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        switch status {
        case errSecSuccess:
            guard let d = out as? Data, d.count == 32 else { throw Failure.other(errSecDecode) }
            return SymmetricKey(data: d)
        case errSecItemNotFound: return nil
        case errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled: throw Failure.needsPermission
        default: throw Failure.other(status)
        }
    }

    /// Always a new key, so an old copy of the face file can't be put back.
    static func create() throws -> SymmetricKey {
        let key = SymmetricKey(size: .bits256)
        try store(key)
        return key
    }

    /// Replaces the stored key and makes it readable by this build.
    static func store(_ key: SymmetricKey) throws {
        delete()
        var q = query
        q[kSecValueData] = key.withUnsafeBytes { Data($0) }
        q[kSecAttrLabel] = "Brim face data"
        q[kSecAttrSynchronizable] = false
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure.other(status) }
    }

    static func delete() {
        let status = SecItemDelete(query as CFDictionary)
        guard status != errSecSuccess, status != errSecItemNotFound else { return }
        // macOS may not let one build remove what another one saved; its own tool can.
        UpdateChecker.run("/usr/bin/security", ["delete-generic-password", "-s", query[kSecAttrService] as! String,
                                                "-a", query[kSecAttrAccount] as! String])
    }
}

/// The encrypted face file (AES-GCM), readable only by this user.
enum FaceStore {
    static var url: URL { FaceModelStore.folder.appendingPathComponent("face.sealed") }
    static var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    static func save(_ profile: FaceProfile) throws {
        let key = try FaceKey.create()
        let sealed = try AES.GCM.seal(JSONEncoder().encode(profile), using: key).combined!
        let fm = FileManager.default
        try fm.createDirectory(at: FaceModelStore.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Private from the first byte, then swapped into place.
        let tmp = FaceModelStore.folder.appendingPathComponent(".\(UUID().uuidString)")
        guard fm.createFile(atPath: tmp.path, contents: sealed, attributes: [.posixPermissions: 0o600]),
              rename(tmp.path, url.path) == 0 else {
            try? fm.removeItem(at: tmp)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    static func load(interactive: Bool) throws -> FaceProfile? {
        guard exists else { return nil }
        guard let key = try FaceKey.read(interactive: interactive) else { throw CocoaError(.fileReadCorruptFile) }
        return try open(with: key)
    }

    static func open(with key: SymmetricKey) throws -> FaceProfile {
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: url))
        let p = try JSONDecoder().decode(FaceProfile.self, from: AES.GCM.open(box, using: key))
        guard p.modelID == FaceModelStore.id, !p.vectors.isEmpty, p.vectors.allSatisfy({ $0.count == FaceVector.length })
        else { throw CocoaError(.fileReadCorruptFile) }
        return p
    }

    static func delete() {
        try? FileManager.default.removeItem(at: url)
        FaceKey.delete()
    }
}

enum Owner {
    /// Touch ID or the Mac's password, asked by macOS itself; Brim never sees either.
    static func confirm(_ reason: String, then done: @escaping (Bool) -> Void) {
        LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            DispatchQueue.main.async { done(ok) }
        }
    }
}
