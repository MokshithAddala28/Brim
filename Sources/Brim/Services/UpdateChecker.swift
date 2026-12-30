import AppKit
import CryptoKit
import Security

/// What proves that an update came from Brim's author: an Ed25519 signature over the
/// version and the .dmg's hash, checked against the public key built into this copy.
enum UpdateSignature {
    /// Must match Tools/sign-update.swift.
    static func message(version: String, sha256: String) -> Data {
        Data("brim-update-v1\n\(version)\n\(sha256)".utf8)
    }

    static func isValid(_ signatureBase64: String, dmg: URL, version: String, publicKeyBase64: String) -> Bool {
        guard let keyData = Data(base64Encoded: publicKeyBase64),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              let signature = Data(base64Encoded: signatureBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              let hash = sha256(of: dmg) else { return false }
        return key.isValidSignature(signature, for: message(version: version, sha256: hash))
    }

    static func sha256(of url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hash = SHA256()
        do {
            while let chunk = try h.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        } catch { return nil }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Checks a GitHub repository's latest release for a newer Brim and installs it.
///
/// The repository ("owner/name") is baked into Info.plist (key BrimUpdateRepo) by
/// build.sh from the UPDATE_REPO file. A release counts when its tag is a version
/// number ("1.2.0" or "v1.2.0") and it has a .dmg and its .dmg.sig attached.
///
/// Installing: download both, check the signature, mount the .dmg, check the app inside is
/// a newer Brim signed with the same certificate, copy it over this one, and restart. An
/// update whose signature is wrong is thrown away. If only the copying fails, the .dmg is
/// opened so it can be dragged in by hand.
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
    private(set) var signatureURL: URL?
    private(set) var pageURL: URL?

    /// "owner/name", or nil if updates aren't set up in this build.
    let repo: String? = {
        let r = (Bundle.main.object(forInfoDictionaryKey: "BrimUpdateRepo") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (r?.isEmpty ?? true) ? nil : r
    }()

    /// Public key updates must be signed with; nil only in builds made without one.
    let publicKey: String? = {
        let k = (Bundle.main.object(forInfoDictionaryKey: "BrimUpdateKey") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (k?.isEmpty ?? true) ? nil : k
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
        guard isConfigured, timer == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.automaticCheck() }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.automaticCheck() }
        timer?.tolerance = 600
    }

    /// The setting may have been switched off since the timer started.
    func automaticCheck() { if Settings.shared.autoCheckUpdates { check(userInitiated: false) } }

    func check(userInitiated: Bool = true, completion: (() -> Void)? = nil) {
        guard let feedURL else { state = .failed("Updates aren't set up in this copy of Brim."); completion?(); return }
        switch state { case .checking, .downloading, .installing: completion?(); return; default: break }
        if userInitiated { state = .checking }
        var req = URLRequest(url: feedURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Brim-Updater", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, response, error in
            if let http = response as? HTTPURLResponse, http.statusCode == 403 || http.statusCode == 429, let repo = self.repo {
                Self.latestFromPage(repo, finish)
            } else { finish(Self.parse(data: data, response: response, error: error)) }
        }.resume()

        func finish(_ result: ParseResult) {
            DispatchQueue.main.async {
                self.lastChecked = Date()
                switch result {
                case .success(let release):
                    self.pageURL = release.page
                    if Self.isNewer(release.version, than: self.currentVersion), release.dmg != nil,
                       self.publicKey != nil, release.signature == nil {
                        if userInitiated { self.state = .failed("Brim \(release.version) isn't signed, so it can't be installed.") }
                    } else if Self.isNewer(release.version, than: self.currentVersion), let dmg = release.dmg {
                        self.dmgURL = dmg
                        self.signatureURL = release.signature
                        self.state = .available(version: release.version)
                    } else {
                        self.state = userInitiated ? .upToDate : (self.availableVersion == nil ? .idle : self.state)
                    }
                case .failure(let msg):
                    if userInitiated { self.state = .failed(msg) }
                }
                completion?()
            }
        }
    }

    /// GitHub answers only 60 questions an hour for everyone behind one address, like a school or
    /// an office. Its web page has no such limit: it forwards to the newest version, whose files
    /// are always named the same way.
    static func latestFromPage(_ repo: String, _ done: @escaping (ParseResult) -> Void) {
        guard let page = URL(string: "https://github.com/\(repo)/releases/latest") else { return done(.failure("No releases found yet.")) }
        var req = URLRequest(url: page, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.httpMethod = "HEAD"
        URLSession.shared.dataTask(with: req) { _, response, error in
            guard error == nil, (response as? HTTPURLResponse)?.statusCode == 200, let end = response?.url, end.path.contains("/releases/tag/") else {
                return done(.failure("GitHub is busy. Try again later."))
            }
            let tag = end.lastPathComponent, version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            let dmg = URL(string: "https://github.com/\(repo)/releases/download/\(tag)/Brim-\(version).dmg")
            done(.success(Release(version: version, dmg: dmg, signature: dmg?.appendingPathExtension("sig"), page: end)))
        }.resume()
    }

    struct Release { let version: String; let dmg: URL?; let signature: URL?; let page: URL? }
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
        func asset(_ suffix: String) -> URL? {
            assets.first { ($0["name"] as? String)?.lowercased().hasSuffix(suffix) == true }
                .flatMap { $0["browser_download_url"] as? String }
                .flatMap(URL.init(string:))
        }
        let page = (json["html_url"] as? String).flatMap(URL.init(string:))
        return .success(Release(version: version, dmg: asset(".dmg"), signature: asset(".dmg.sig"), page: page))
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
        guard let dmgURL, let version = availableVersion else { completion?(false); return }
        state = .downloading
        guard publicKey != nil else { download(dmgURL, version: version, signature: nil, relaunch: relaunch, completion: completion); return }
        guard let signatureURL else {
            state = .failed("The update isn't signed, so it wasn't installed.")
            completion?(false)
            return
        }
        URLSession.shared.dataTask(with: signatureURL) { data, response, _ in
            let ok = (response as? HTTPURLResponse).map { $0.statusCode == 200 } ?? true
            let signature = ok ? data.flatMap { $0.count < 1000 ? String(data: $0, encoding: .utf8) : nil } : nil
            DispatchQueue.main.async {
                guard let signature else {
                    self.state = .failed("Download failed. Try again later.")
                    completion?(false)
                    return
                }
                self.download(dmgURL, version: version, signature: signature, relaunch: relaunch, completion: completion)
            }
        }.resume()
    }

    private func download(_ dmgURL: URL, version: String, signature: String?, relaunch: Bool, completion: ((Bool) -> Void)?) {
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
                let result = self.installFromDMG(dmg, version: version, signature: signature)
                DispatchQueue.main.async {
                    switch result {
                    case .success:
                        try? FileManager.default.removeItem(at: dmg)
                        completion?(true)
                        if relaunch { self.relaunch() } else { self.state = .idle }
                    case .rejected(let msg):
                        // Not from Brim's author: never offer it, not even by hand.
                        try? FileManager.default.removeItem(at: dmg)
                        self.state = .failed(msg)
                        completion?(false)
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

    enum InstallResult { case success, failure(String), rejected(String) }

    /// Runs off the main thread.
    private func installFromDMG(_ dmg: URL, version: String, signature: String?) -> InstallResult {
        if let publicKey {
            guard let signature, UpdateSignature.isValid(signature, dmg: dmg, version: version, publicKeyBase64: publicKey) else {
                return .rejected("The update's signature isn't valid, so it wasn't installed.")
            }
        }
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
              newVersion == version, Self.isNewer(newVersion, than: currentVersion) else {
            return .rejected("The download wasn't a newer Brim, so it wasn't installed.")
        }
        guard Self.run("/usr/bin/codesign", ["--verify", "--deep", newApp.path]) == 0 else {
            return .rejected("The update's signature didn't check out, so it wasn't installed.")
        }
        guard Self.hasSameSigner(newApp) else {
            return .rejected("The update was signed by someone else, so it wasn't installed.")
        }
        // Copy next to the current app, then swap, so a failure never leaves no Brim at all.
        let target = Bundle.main.bundleURL
        let staged = target.deletingLastPathComponent().appendingPathComponent(".Brim-update.app")
        try? FileManager.default.removeItem(at: staged)
        guard Self.run("/usr/bin/ditto", [newApp.path, staged.path]) == 0 else {
            return .failure("Couldn't write to \(target.deletingLastPathComponent().path).")
        }
        // Give the new version Brim's keychain items while both are still on disk to be checked.
        // If it doesn't work, macOS just asks once after the update.
        let secrets = FaceHandover.collect()
        _ = FaceHandover.give(secrets, to: staged)
        do {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: staged)
        } catch {
            FaceHandover.takeBack(secrets)
            try? FileManager.default.removeItem(at: staged)
            return .failure("Couldn't replace Brim: \(error.localizedDescription)")
        }
        // Files we downloaded ourselves aren't quarantined, but make sure.
        _ = Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", target.path])
        return .success
    }

    /// True if `app` is signed with the same certificate as this running copy. Copies signed
    /// ad hoc (development builds) have no certificate to compare, so they skip this check.
    static func hasSameSigner(_ app: URL) -> Bool {
        var me: SecCode?, mine: SecStaticCode?, requirement: SecRequirement?, theirs: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess, let mine,
              SecCodeCopySigningInformation(mine, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return false }
        let certificates = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [Any] ?? []
        if certificates.isEmpty { return true }
        guard SecCodeCopyDesignatedRequirement(mine, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, [], &theirs) == errSecSuccess, let theirs else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(theirs, flags, requirement) == errSecSuccess
    }

    private func relaunch() {
        let path = Bundle.main.bundleURL.path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Opening it while the old one is still quitting does nothing, so wait until it's gone.
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open \"$2\"", "sh", String(getpid()), path]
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
