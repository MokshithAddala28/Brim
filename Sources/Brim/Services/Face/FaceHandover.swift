import CryptoKit
import Foundation
import Security

// Adapted from FakeID for Mac (MIT, see THIRD_PARTY.md).

/// Passes the key of the face file to a new version during an update. macOS ties keychain
/// items to the exact build, so otherwise it would ask for permission after each update, and
/// nobody can answer that on the lock screen.
///
/// The old version starts the new one (`--adopt-face`), checks that running process against its
/// own signature and sends the key through a private pipe. The new one checks in turn that it
/// was started by a Brim signed the same way, then stores the key as its own.
enum FaceHandover {
    static var isAdopting: Bool { CommandLine.arguments.contains("--adopt-face") }

    /// Runs in the old version, before it's replaced. True if there was nothing to do or it worked.
    static func give(to app: URL) -> Bool {
        guard FaceStore.exists, let key = try? FaceKey.read(interactive: false) else { return !FaceStore.exists }
        guard let requirement = ownRequirement() else { return false }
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
        // Only the version that made a keychain item can replace it, so make room first. The key
        // is still in memory here and goes back if anything fails.
        FaceKey.delete()
        try? pipe.fileHandleForWriting.write(contentsOf: key.withUnsafeBytes { Data($0) })
        try? pipe.fileHandleForWriting.close()
        // Never hang the update on it.
        let end = Date().addingTimeInterval(10)
        while child.isRunning, Date() < end { usleep(50_000) }
        if child.isRunning { child.terminate(); child.waitUntilExit() }
        if child.terminationStatus == 0 { return true }
        takeBack(key)
        return false
    }

    /// Makes the key this version's own again, if the update failed after the handover.
    static func takeBack(_ key: SymmetricKey) {
        if (try? FaceKey.read(interactive: false)) == nil { try? FaceKey.store(key) }
    }

    /// Runs in the new version. Returns the exit code.
    static func adopt() -> Int32 {
        guard let requirement = ownRequirement(), isSigned(pid: getppid(), requirement) else { return 2 }
        guard let data = try? FileHandle.standardInput.readToEnd(), data.count == 32, FaceStore.exists else { return 3 }
        let key = SymmetricKey(data: data)
        // It must really be the key of the saved face, so this can't be used to plant another one.
        guard (try? FaceStore.open(with: key)) != nil else { return 4 }
        return (try? FaceKey.store(key)) != nil ? 0 : 5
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
