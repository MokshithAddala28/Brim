import AppKit

/// Opened from the disk image or Downloads, Brim offers to put itself in Applications. Otherwise
/// people allow it in Privacy & Security, drag it to Applications, and have to allow that copy too.
enum SelfInstaller {
    enum Problem: Error { case copy }

    /// True if this copy is about to quit because the one in Applications takes over.
    static func offer() -> Bool {
        let here = Bundle.main.bundleURL
        guard isTemporary(here) else { return false }
        let apps = folder()
        let there = apps.appendingPathComponent("Brim.app")
        let old = Bundle(url: there)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        // Already there, and at least as new: just use that one.
        if let old, !UpdateChecker.isNewer(UpdateChecker.shared.currentVersion, than: old) { open(there); return true }

        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = old == nil ? "Move Brim to Applications?" : "Update Brim in Applications?"
        a.informativeText = "Brim does this for you, and you won't have to allow it in Privacy & Security again."
        a.addButton(withTitle: old == nil ? "Move to Applications" : "Update")
        a.addButton(withTitle: "Not Now")
        guard a.runModal() == .alertFirstButtonReturn else { return false }
        quitOthers()
        do { try install(here, to: there) } catch {
            let sorry = NSAlert()
            sorry.messageText = "Brim couldn't be moved"
            sorry.informativeText = "Drag Brim to the Applications folder yourself, then open it from there."
            sorry.runModal()
            return false
        }
        open(there)
        return true
    }

    /// A disk image, Downloads, or the hidden read-only place macOS runs freshly downloaded apps from.
    static func isTemporary(_ app: URL) -> Bool {
        let p = app.path
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].path
        return p.hasPrefix("/Volumes/") || p.contains("/AppTranslocation/") || p.hasPrefix(downloads + "/")
    }

    private static func folder() -> URL {
        let all = URL(fileURLWithPath: "/Applications")
        if FileManager.default.isWritableFile(atPath: all.path) { return all }
        let mine = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        try? FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
        return mine
    }

    /// Copies next to the final place first, so a failure never leaves a broken Brim or none at all.
    static func install(_ app: URL, to target: URL) throws {
        let fm = FileManager.default
        let staged = target.deletingLastPathComponent().appendingPathComponent(".Brim-new.app")
        try? fm.removeItem(at: staged)
        defer { try? fm.removeItem(at: staged) }
        guard UpdateChecker.run("/usr/bin/ditto", [app.path, staged.path]) == 0,
              UpdateChecker.run("/usr/bin/codesign", ["--verify", "--deep", staged.path]) == 0 else { throw Problem.copy }
        // This very app is running, so its owner has already allowed it.
        _ = UpdateChecker.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", staged.path])
        if fm.fileExists(atPath: target.path) { _ = try fm.replaceItemAt(target, withItemAt: staged) }
        else { try fm.moveItem(at: staged, to: target) }
    }

    private static func quitOthers() {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != getpid() }
        others.forEach { $0.terminate() }
        let end = Date().addingTimeInterval(3)
        while others.contains(where: { !$0.isTerminated }), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    }

    /// Opens it once this copy has quit, so macOS doesn't just bring this one forward.
    private static func open(_ app: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open \"$2\"", "sh", String(getpid()), app.path]
        try? p.run()
    }
}
