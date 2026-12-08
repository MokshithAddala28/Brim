import AppKit

/// Checks a GitHub repository's latest release for a newer Brim and installs it.
///
/// The repository ("owner/name") is baked into Info.plist (key BrimUpdateRepo) by
/// build.sh from the UPDATE_REPO file. A release counts when its tag is a version
/// number ("1.2.0" or "v1.2.0") and it has a .dmg attached.
///
/// Installing: download the .dmg, mount it, check the app inside really is Brim,
/// copy it over this copy of Brim, and restart. If anything fails, the .dmg is
/// opened instead so it can be dragged in by hand.
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String)
        case downloading
        case installing
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lastChecked: Date?
    private(set) var dmgURL: URL?
    private(set) var pageURL: URL?

    /// "owner/name", or nil if updates aren't set up in this build.
    let repo: String? = {
        let r = (Bundle.main.object(forInfoDictionaryKey: "BrimUpdateRepo") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (r?.isEmpty ?? true) ? nil : r
    }()

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var isConfigured: Bool { feedURL != nil }

    var availableVersion: String? {
        if case .available(let v) = state { return v }
        return nil
    }

    /// Self-test only: read release info from here instead of GitHub.
    var testFeedURL: URL?

    /// Where the release info comes from.
    private var feedURL: URL? {
        if SelfTest.isActive { return testFeedURL }
        guard let repo else { return nil }
        return URL(string: "https://api.github.com/repos/\(repo)/releases/latest")
    }

    private var timer: Timer?

    private init() {}

    /// Check now, then every 6 hours.
    func startAutomaticChecks() {
        guard isConfigured else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.check(userInitiated: false) }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            self?.check(userInitiated: false)
        }
        timer?.tolerance = 600
    }

    func check(userInitiated: Bool = true, completion: (() -> Void)? = nil) {
        guard let feedURL else { state = .failed("Updates aren't set up in this copy of Brim."); completion?(); return }
        switch state { case .checking, .downloading, .installing: completion?(); return; default: break }
        if userInitiated { state = .checking }
        var req = URLRequest(url: feedURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Brim-Updater", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, response, error in
            let result = Self.parse(data: data, response: response, error: error)
            DispatchQueue.main.async {
                self.lastChecked = Date()
                switch result {
                case .success(let release):
                    self.pageURL = release.page
                    if Self.isNewer(release.version, than: self.currentVersion), let dmg = release.dmg {
                        self.dmgURL = dmg
                        self.state = .available(version: release.version)
                    } else {
                        self.state = userInitiated ? .upToDate : (self.availableVersion == nil ? .idle : self.state)
                    }
                case .failure(let msg):
                    if userInitiated { self.state = .failed(msg) }
                }
                completion?()
            }
        }.resume()
    }

    struct Release { let version: String; let dmg: URL?; let page: URL? }
    enum ParseResult { case success(Release), failure(String) }

    static func parse(data: Data?, response: URLResponse?, error: Error?) -> ParseResult {
        if let error { return .failure("Couldn't reach GitHub (\(error.localizedDescription)).") }
        if let http = response as? HTTPURLResponse, http.statusCode == 404 {
            return .failure("No releases found yet.")
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            return .failure("GitHub answered \(http.statusCode). Try again later.")
        }
        guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else {
            return .failure("Couldn't read the release information.")
        }
        let version = tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
        let assets = json["assets"] as? [[String: Any]] ?? []
        let dmg = assets.first { ($0["name"] as? String)?.lowercased().hasSuffix(".dmg") == true }
            .flatMap { $0["browser_download_url"] as? String }
            .flatMap(URL.init(string:))
        let page = (json["html_url"] as? String).flatMap(URL.init(string:))
        return .success(Release(version: version, dmg: dmg, page: page))
    }

    /// Compares dotted version numbers: "1.10.0" is newer than "1.9.3".
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    // MARK: Installing

    /// Download, verify and install the available update, then restart Brim.
    /// `relaunch: false` is for the self-test.
    func install(relaunch: Bool = true, completion: ((Bool) -> Void)? = nil) {
        guard let dmgURL, availableVersion != nil else { completion?(false); return }
        state = .downloading
        URLSession.shared.downloadTask(with: dmgURL) { tmp, response, error in
            guard let tmp, error == nil,
                  (response as? HTTPURLResponse).map({ $0.statusCode == 200 }) ?? true else {
                DispatchQueue.main.async {
                    self.state = .failed("Download failed. Try again later.")
                    completion?(false)
                }
                return
            }
            let dmg = FileManager.default.temporaryDirectory.appendingPathComponent("Brim-update-\(UUID().uuidString).dmg")
            try? FileManager.default.moveItem(at: tmp, to: dmg)
            DispatchQueue.main.async { self.state = .installing }
            DispatchQueue.global(qos: .userInitiated).async {
                let result = self.installFromDMG(dmg)
                DispatchQueue.main.async {
                    switch result {
                    case .success:
                        try? FileManager.default.removeItem(at: dmg)
                        completion?(true)
                        if relaunch { self.relaunch() } else { self.state = .idle }
                    case .failure(let msg):
                        // Fall back: show the .dmg so it can be dragged in by hand.
                        self.state = .failed(msg)
                        if relaunch {
                            let keep = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
                                .appendingPathComponent(self.dmgURL?.lastPathComponent ?? "Brim.dmg")
                            try? FileManager.default.removeItem(at: keep)
                            if (try? FileManager.default.moveItem(at: dmg, to: keep)) != nil {
                                NSWorkspace.shared.open(keep)
                            }
                        }
                        completion?(false)
                    }
                }
            }
        }.resume()
    }

    enum InstallResult { case success, failure(String) }

    /// Runs off the main thread.
    private func installFromDMG(_ dmg: URL) -> InstallResult {
        let mount = FileManager.default.temporaryDirectory.appendingPathComponent("brim-mount-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        defer {
            _ = Self.run("/usr/bin/hdiutil", ["detach", mount.path, "-force", "-quiet"])
            try? FileManager.default.removeItem(at: mount)
        }
        guard Self.run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen",
                                            "-mountpoint", mount.path, "-quiet"]) == 0 else {
            return .failure("Couldn't open the downloaded update.")
        }
        let newApp = mount.appendingPathComponent("Brim.app")
        guard let info = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              let newVersion = info["CFBundleShortVersionString"] as? String,
              Self.isNewer(newVersion, than: currentVersion) else {
            return .failure("The download wasn't a newer Brim, so it wasn't installed.")
        }
        guard Self.run("/usr/bin/codesign", ["--verify", "--deep", newApp.path]) == 0 else {
            return .failure("The update's signature didn't check out, so it wasn't installed.")
        }
        // Copy next to the current app, then swap, so a failure never leaves no Brim at all.
        let target = Bundle.main.bundleURL
        let staged = target.deletingLastPathComponent().appendingPathComponent(".Brim-update.app")
        try? FileManager.default.removeItem(at: staged)
        guard Self.run("/usr/bin/ditto", [newApp.path, staged.path]) == 0 else {
            return .failure("Couldn't write to \(target.deletingLastPathComponent().path).")
        }
        do {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: staged)
        } catch {
            try? FileManager.default.removeItem(at: staged)
            return .failure("Couldn't replace Brim: \(error.localizedDescription)")
        }
        // Files we downloaded ourselves aren't quarantined, but make sure.
        _ = Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", target.path])
        return .success
    }

    private func relaunch() {
        let path = Bundle.main.bundleURL.path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? p.run()
        NSApp.terminate(nil)
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// Self-test only.
    func debugSet(_ s: State) { state = s }
}
