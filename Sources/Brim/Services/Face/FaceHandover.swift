import CryptoKit
import Foundation
import Security

// Adapted from FakeID for Mac (MIT, see THIRD_PARTY.md).

/// Passes Brim's keychain items (the face key, and the password if face unlock is on) to a new
/// version during an update. macOS ties keychain
/// items to the exact build, so otherwise it would ask for permission after each update, and
/// nobody can answer that on the lock screen.
///
/// The old version starts the new one (`--adopt-face`), checks that running process against its
/// own signature and sends them through a private pipe. The new one checks in turn that it
/// was started by a Brim signed the same way, then stores them as its own.
enum FaceHandover {
    static var isAdopting: Bool { CommandLine.arguments.contains("--adopt-face") }

    typealias Items = [String: Data]

    /// What this version can pass on without asking anyone. Empty if there's nothing, or not all of it.
    static func collect() -> Items {
        guard FaceStore.exists else { return [:] }
        var items = Items()
        for s in Secret.allCases where s.exists {
            guard let d = try? s.read(interactive: false) else { return [:] }
            items[s.rawValue] = d
        }
        return items
    }

    /// Runs in the old version, before it's replaced.
    static func give(_ items: Items, to app: URL) -> Bool {
        guard !items.isEmpty, let requirement = ownRequirement(), let payload = try? JSONEncoder().encode(items) else { return false }
        let child = Process(), pipe = Pipe()
        child.executableURL = app.appendingPathComponent("Contents/MacOS/Brim")
        child.arguments = ["--adopt-face"] + (SelfTest.isActive ? ["--selftest"] : [])
        child.standardInput = pipe
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        // If the new version quits early, that mustn't take this one down.
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        guard (try? child.run()) != nil else { return false }
        guard isSigned(pid: child.processIdentifier, requirement) else { child.terminate(); return false }
        // Only the version that made a keychain item can replace it, so make room first. They're
        // still in memory here and go back if anything fails.
        Secret.allCases.forEach { $0.delete() }
        try? pipe.fileHandleForWriting.write(contentsOf: payload)
        try? pipe.fileHandleForWriting.close()
        // Never hang the update on it.
        let end = Date().addingTimeInterval(10)
        while child.isRunning, Date() < end { usleep(50_000) }
        if child.isRunning { child.terminate(); child.waitUntilExit() }
        if child.terminationStatus == 0 { return true }
        takeBack(items)
        return false
    }

    /// Makes them this version's own again, if the update failed.
    static func takeBack(_ items: Items) {
        for s in Secret.allCases {
            if let d = items[s.rawValue], (try? s.read(interactive: false)) != d { try? s.store(d) }
        }
    }

    /// Runs in the new version. Returns the exit code.
    static func adopt() -> Int32 {
        guard let requirement = ownRequirement(), isSigned(pid: getppid(), requirement) else { return 2 }
        guard let data = try? FileHandle.standardInput.readToEnd(), data.count < 10_000,
              let items = try? JSONDecoder().decode(Items.self, from: data), let key = items[Secret.faceKey.rawValue] else { return 3 }
        // It must really be the key of the saved face, so this can't be used to plant another one.
        guard key.count == 32, (try? FaceStore.open(with: SymmetricKey(data: key))) != nil else { return 4 }
        for s in Secret.allCases {
            if let d = items[s.rawValue], (try? s.store(d)) == nil { return 5 }
        }
        return 0
    }

    /// "Brim, signed with this certificate". nil for ad hoc builds, which have no certificate to trust.
    private static func ownRequirement() -> SecRequirement? {
        var me: SecCode?, mine: SecStaticCode?, requirement: SecRequirement?, info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess, let mine,
              SecCodeCopySigningInformation(mine, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let certificates = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [Any], !certificates.isEmpty,
              SecCodeCopyDesignatedRequirement(mine, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }

    private static func isSigned(pid: pid_t, _ requirement: SecRequirement) -> Bool {
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code) == errSecSuccess,
              let code else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
