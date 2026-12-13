import CryptoKit
import Foundation

/// The recognition network: downloaded once, when someone sets up face recognition.
/// The exact files are pinned by hash, so a swapped or damaged model is never loaded.
final class FaceModelStore: NSObject, ObservableObject, URLSessionDownloadDelegate {
    enum State: Equatable { case missing, downloading(Double), checking, ready, failed(String) }

    static let id = "auraface-v1-p8"
    static let megabytes = 63
    static let source = URL(string: "https://github.com/dr-apple/fakeid-for-mac/releases/download/model-v1/AuraFace.mlmodelc.zip")!
    private static let zipSHA256 = "3f67345275010ecc254725bd7e87e51b216cb295c9c57ce8ec4103f000cf35e2"
    private static let filesSHA256 = "55113daf66a7bdff773f42f9089f7d1f1494145e299aa02d0cb60d3003ebea9d"

    @Published private(set) var state: State = .missing
    private var session: URLSession?

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(SelfTest.isActive ? "Brim/Face-selftest" : "Brim/Face")
    }
    static var modelURL: URL { folder.appendingPathComponent("AuraFace.mlmodelc") }

    override init() {
        super.init()
        if FileManager.default.fileExists(atPath: Self.modelURL.path) { state = .ready }
    }

    func download() {
        switch state { case .downloading, .checking, .ready: return; default: break }
        state = .downloading(0)
        let s = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        session = s
        s.downloadTask(with: Self.source).resume()
    }

    func cancel() {
        session?.invalidateAndCancel(); session = nil
        if case .downloading = state { state = .missing }
    }

    func remove() {
        cancel()
        try? FileManager.default.removeItem(at: Self.modelURL)
        state = .missing
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64,
                    totalBytesWritten done: Int64, totalBytesExpectedToWrite total: Int64) {
        guard total > 0 else { return }
        let f = Double(done) / Double(total)
        DispatchQueue.main.async { if s === self.session, case .downloading = self.state { self.state = .downloading(f) } }
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo file: URL) {
        let ok = (downloadTask.response as? HTTPURLResponse)?.statusCode == 200
        DispatchQueue.main.async { if s === self.session { self.state = .checking } }
        let problem = ok ? Self.install(zip: file) : "The download failed. Try again later."
        DispatchQueue.main.async {
            guard s === self.session else { return }
            self.session = nil
            self.state = problem.map(State.failed) ?? .ready
        }
        s.finishTasksAndInvalidate()
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        DispatchQueue.main.async {
            guard s === self.session else { return }
            self.session = nil
            self.state = .failed("The download failed (\(error.localizedDescription)).")
        }
        s.finishTasksAndInvalidate()
    }

    /// Checks the hash, unpacks, and moves the model into place. Returns a message on failure.
    static func install(zip: URL) -> String? {
        guard UpdateSignature.sha256(of: zip) == zipSHA256 else { return "The download was damaged, so it wasn't used." }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let tmp = folder.appendingPathComponent(".unpack-\(UUID().uuidString)")
            defer { try? fm.removeItem(at: tmp) }
            guard UpdateChecker.run("/usr/bin/ditto", ["-x", "-k", zip.path, tmp.path]) == 0 else { return "Couldn't unpack the download." }
            let unpacked = tmp.appendingPathComponent("AuraFace.mlmodelc")
            guard fm.fileExists(atPath: unpacked.path) else { return "Couldn't unpack the download." }
            try? fm.removeItem(at: modelURL)
            try fm.moveItem(at: unpacked, to: modelURL)
            return nil
        } catch { return "Couldn't save the download (\(error.localizedDescription))." }
    }

    /// Called right before the model is loaded: true if its files are exactly the expected ones.
    static var isIntact: Bool { treeHash(modelURL) == filesSHA256 }

    /// One hash over every file in the model (names and contents).
    static func treeHash(_ root: URL) -> String? {
        guard let names = try? FileManager.default.subpathsOfDirectory(atPath: root.path) else { return nil }
        var all = SHA256()
        for name in names.sorted() where !name.hasSuffix(".DS_Store") {
            let file = root.appendingPathComponent(name)
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder)
            if isFolder.boolValue { continue }
            guard let h = UpdateSignature.sha256(of: file) else { return nil }
            all.update(data: Data("\(name)\n\(h)\n".utf8))
        }
        return all.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
