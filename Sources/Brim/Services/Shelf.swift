import AppKit
import UniformTypeIdentifiers

/// Things parked in the notch. Files stay where they are and only their paths are kept. Anything
/// that isn't a file yet (a photo dragged out of an app, a link, some text) is saved as one in
/// Brim's own folder, and deleted from there when it leaves the shelf.
final class Shelf: ObservableObject {
    @Published private(set) var urls: [URL] = []
    private let key = SelfTest.isActive ? "shelf.paths.selftest" : "shelf.paths"

    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(SelfTest.isActive ? "Brim/Shelf-selftest" : "Brim/Shelf")
    /// Where a drop waits until it's clear where it goes.
    private static let arrivals = FileManager.default.temporaryDirectory
        .appendingPathComponent(SelfTest.isActive ? "Brim-drops-selftest" : "Brim-drops")

    init() {
        let paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        restore(paths)
        // Plugged in again: its files are back.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, !self.away.isEmpty else { return }
            self.restore(self.urls.map(\.path) + self.away)
        }
        try? FileManager.default.removeItem(at: Self.arrivals)
    }

    /// Files on a drive that isn't plugged in: not shown, but not forgotten either.
    private var away: [String] = []

    private func restore(_ paths: [String]) {
        let there = paths.filter { FileManager.default.fileExists(atPath: $0) }
        away = paths.filter { !there.contains($0) && Self.isOnMissingDrive($0) }
        urls = there.map { URL(fileURLWithPath: $0) }
    }

    static func isOnMissingDrive(_ path: String) -> Bool {
        let p = path.split(separator: "/")
        return p.count > 2 && p[0] == "Volumes" && !FileManager.default.fileExists(atPath: "/Volumes/\(p[1])")
    }

    /// True for Brim's own copies, never for the user's files.
    static func owns(_ url: URL) -> Bool { inside(folder, url) || inside(arrivals, url) }

    private static func inside(_ dir: URL, _ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(dir.standardizedFileURL.path + "/")
    }

    /// A new place for something called `name`, in a folder of its own so names never clash.
    static func arrival(_ name: String) throws -> URL {
        let dir = arrivals.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespacesAndNewlines).union(.controlCharacters))
        let ext = (safe as NSString).pathExtension
        var base = (safe as NSString).deletingPathExtension
        while base.utf8.count > 180 { base.removeLast() } // macOS stops at 255 bytes
        return dir.appendingPathComponent((base.isEmpty ? "Item" : base) + (ext.isEmpty ? "" : "." + ext))
    }

    /// Returns false if it couldn't be kept.
    @discardableResult
    func add(_ url: URL) -> Bool {
        guard !urls.contains(where: { $0.path == url.path }) else { return true }
        var url = url
        // Not here to stay: a fresh drop, or a file macOS clears away by itself, like a new screenshot's preview.
        if Self.inside(Self.arrivals, url) || Self.inside(URL(fileURLWithPath: NSTemporaryDirectory()).deletingLastPathComponent(), url) {
            let dir = Self.folder.appendingPathComponent(UUID().uuidString), kept = dir.appendingPathComponent(url.lastPathComponent)
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: url, to: kept)
            } catch {
                try? FileManager.default.removeItem(at: dir)
                return false
            }
            url = kept
        }
        urls.append(url)
        save()
        return true
    }

    func remove(_ url: URL) {
        urls.removeAll { $0 == url }
        save()
        discard(url)
    }

    func clear() {
        let old = urls
        urls.removeAll()
        away = []
        save()
        old.forEach(discard)
    }

    /// Deletes Brim's copy. The user's own files are never touched.
    private func discard(_ url: URL) {
        guard Self.inside(Self.folder, url) else { return }
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    func airDrop(_ items: [URL]? = nil) {
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: (items ?? urls).map { Self.link(in: $0) ?? $0 })
    }

    // MARK: Zip

    @Published private(set) var isZipping = false

    /// Packs these (or everything) into one zip, which joins them on the shelf. The originals stay as they are.
    func zip(_ items: [URL]? = nil) {
        let items = items ?? urls
        guard !items.isEmpty, !isZipping else { return }
        isZipping = true
        DispatchQueue.global(qos: .userInitiated).async {
            let made = try? Self.makeZip(items)
            DispatchQueue.main.async { [weak self] in
                self?.isZipping = false
                guard let made, self?.add(made) == true else { NSSound.beep(); return }
                try? FileManager.default.removeItem(at: made.deletingLastPathComponent())
            }
        }
    }

    static func makeZip(_ items: [URL]) throws -> URL {
        let fm = FileManager.default
        let out = try arrival((items.count == 1 ? items[0].deletingPathExtension().lastPathComponent : "\(items.count) items") + ".zip")
        // Side by side in one folder first. On the same disk these copies take no time or space.
        let together = out.deletingLastPathComponent().appendingPathComponent("together")
        try fm.createDirectory(at: together, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: together) }
        for u in items {
            var to = together.appendingPathComponent(u.lastPathComponent), n = 2
            while fm.fileExists(atPath: to.path) {
                let name = u.deletingPathExtension().lastPathComponent + " \(n)"
                to = together.appendingPathComponent(u.pathExtension.isEmpty ? name : name + "." + u.pathExtension)
                n += 1
            }
            try fm.copyItem(at: u, to: to)
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", "--sequesterRsrc", together.path, out.path]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        return out
    }

    private func save() {
        UserDefaults.standard.set(urls.map(\.path) + away, forKey: key)
    }

    // MARK: Links and text

    static func saveLink(_ link: URL) throws -> URL {
        let out = try arrival((link.host ?? link.absoluteString) + ".webloc")
        try PropertyListSerialization.data(fromPropertyList: ["URL": link.absoluteString], format: .xml, options: 0).write(to: out)
        return out
    }

    static func saveText(_ text: String) throws -> URL {
        let first = text.split(whereSeparator: \.isNewline).first { $0.contains { $0.isLetter || $0.isNumber } } ?? "Text"
        let out = try arrival(String(first.prefix(30)) + ".txt")
        try text.write(to: out, atomically: true, encoding: .utf8)
        return out
    }

    /// The address in a link Brim saved.
    static func link(in url: URL) -> URL? {
        guard owns(url), url.pathExtension == "webloc", let d = try? Data(contentsOf: url),
              let p = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any] else { return nil }
        return (p["URL"] as? String).flatMap(URL.init(string:))
    }

    /// What dragging an item out gives: links and text as themselves, everything else as the file.
    static func provider(for url: URL) -> NSItemProvider {
        if let l = link(in: url) { return NSItemProvider(object: l as NSURL) }
        if owns(url), url.pathExtension == "txt", let t = try? String(contentsOf: url, encoding: .utf8) { return NSItemProvider(object: t as NSString) }
        return NSItemProvider(contentsOf: url) ?? NSItemProvider()
    }
}
