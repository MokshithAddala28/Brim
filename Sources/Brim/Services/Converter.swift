import AppKit
import AVFoundation
import PDFKit
import UniformTypeIdentifiers
import WebKit

/// What a dropped file can be turned into. Everything runs on the Mac with built-in tools;
/// nothing is uploaded.
enum ConvertTarget: String, CaseIterable, Identifiable {
    case pdf, docx, rtf, txt, html, png, jpeg, heic, tiff, mp4, mov, m4a, wav, aiff
    var id: String { rawValue }

    var title: String {
        switch self {
        case .pdf: return "PDF"
        case .docx: return "Word"
        case .rtf: return "RTF"
        case .txt: return "Text"
        case .html: return "Web page"
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        case .heic: return "HEIC"
        case .tiff: return "TIFF"
        case .mp4: return "MP4"
        case .mov: return "MOV"
        case .m4a: return "M4A"
        case .wav: return "WAV"
        case .aiff: return "AIFF"
        }
    }

    var ext: String {
        switch self {
        case .jpeg: return "jpg"
        case .txt: return "txt"
        default: return rawValue
        }
    }
}

enum ConvertKind {
    case document, pdf, image, video, audio

    var label: String {
        switch self {
        case .document: return "Document"
        case .pdf: return "PDF"
        case .image: return "Image"
        case .video: return "Video"
        case .audio: return "Audio"
        }
    }

    static let documentExtensions: Set<String> = ["doc", "docx", "odt", "rtf", "rtfd", "txt", "text", "md", "html", "htm", "webarchive"]

    init?(url: URL) {
        let ext = url.pathExtension.lowercased()
        if Self.documentExtensions.contains(ext) { self = .document; return }
        guard let type = UTType(filenameExtension: ext) else { return nil }
        if type.conforms(to: .pdf) { self = .pdf }
        else if type.conforms(to: .image) { self = .image }
        else if type.conforms(to: .movie) || type.conforms(to: .video) { self = .video }
        else if type.conforms(to: .audio) { self = .audio }
        else { return nil }
    }

    var targets: [ConvertTarget] {
        switch self {
        case .document: return [.pdf, .docx, .rtf, .txt, .html]
        case .pdf: return [.png, .jpeg, .txt]
        case .image: return [.png, .jpeg, .heic, .tiff, .pdf]
        case .video: return [.mp4, .mov, .m4a]
        case .audio: return [.m4a, .wav, .aiff]
        }
    }
}

struct ConvertError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ m: String) { message = m }
}

/// One drop onto the Convert zone: the files, the choices, and how it's going.
final class ConvertSession: ObservableObject, Identifiable {
    enum State: Equatable {
        case choose
        case working(ConvertTarget, done: Int)
        case done([URL])
        case failed(String)
    }

    let files: [URL]
    let kind: ConvertKind
    @Published private(set) var state: State = .choose

    init?(urls: [URL]) {
        guard let first = urls.first(where: { ConvertKind(url: $0) != nil }), let kind = ConvertKind(url: first) else { return nil }
        self.kind = kind
        files = urls.filter { ConvertKind(url: $0) == kind }
    }

    /// Formats offered: the kind's list, minus the one every file already is.
    var targets: [ConvertTarget] {
        let aliases = ["jpeg": "jpg", "tif": "tiff", "htm": "html", "text": "txt", "aif": "aiff"]
        let exts = Set(files.map { f -> String in
            let e = f.pathExtension.lowercased()
            return aliases[e] ?? e
        })
        return kind.targets.filter { !(exts.count == 1 && exts.contains($0.ext)) }
    }

    var isWorking: Bool { if case .working = state { return true } else { return false } }

    func reset() { state = .choose }

    func run(_ target: ConvertTarget) {
        guard !isWorking else { return }
        state = .working(target, done: 0)
        var results: [URL] = []
        var queue = files
        func next() {
            guard !queue.isEmpty else { state = .done(results); return }
            let url = queue.removeFirst()
            Converter.convert(url, to: target) { [weak self] result in
                guard let self else { return }
                switch result {
                case .success(let out):
                    results.append(out)
                    self.state = .working(target, done: results.count)
                    next()
                case .failure(let e):
                    self.state = .failed("\(url.lastPathComponent): \(e.localizedDescription)")
                }
            }
        }
        next()
    }
}

enum Converter {
    /// Converts one file; `completion` is called on the main thread with the new file
    /// (or folder, for a many-page PDF turned into pictures).
    static func convert(_ url: URL, to target: ConvertTarget, completion: @escaping (Result<URL, Error>) -> Void) {
        let finish: (Result<URL, Error>) -> Void = { r in DispatchQueue.main.async { completion(r) } }
        guard let kind = ConvertKind(url: url) else { return finish(.failure(ConvertError("Brim can't convert this kind of file."))) }
        let out = destination(for: url, ext: target.ext)
        switch kind {
        case .document:
            if target == .pdf {
                let ext = url.pathExtension.lowercased()
                if ["doc", "docx"].contains(ext) {
                    OfficePDF.render(url, to: out) { r in
                        if case .success = r { return finish(r) }
                        // Quick Look couldn't lay it out: fall back to the text engine.
                        DispatchQueue.main.async { finish(Result { try textPDF(url, to: out) }) }
                    }
                } else {
                    DispatchQueue.main.async { finish(Result { try textPDF(url, to: out) }) }
                }
            } else {
                DispatchQueue.global(qos: .userInitiated).async { finish(Result { try textDocument(url, to: out, target) }) }
            }
        case .image:
            DispatchQueue.global(qos: .userInitiated).async { finish(Result { try image(url, to: out, target) }) }
        case .pdf:
            DispatchQueue.global(qos: .userInitiated).async { finish(Result { try fromPDF(url, to: out, target) }) }
        case .video:
            video(url, to: out, target, finish)
        case .audio:
            DispatchQueue.global(qos: .userInitiated).async { finish(Result { try audio(url, to: out, target) }) }
        }
    }

    // MARK: Where results go

    /// Next to the original as "Name.ext" (or "Name 2.ext"…); Downloads if that folder is read-only.
    static func destination(for url: URL, ext: String, folder: Bool = false) -> URL {
        var dir = url.deletingLastPathComponent()
        if !FileManager.default.isWritableFile(atPath: dir.path) {
            dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        }
        let base = url.deletingPathExtension().lastPathComponent
        func make(_ n: Int) -> URL {
            let name = n == 1 ? base : "\(base) \(n)"
            return folder ? dir.appendingPathComponent(name) : dir.appendingPathComponent(name).appendingPathExtension(ext)
        }
        var n = 1
        while FileManager.default.fileExists(atPath: make(n).path) { n += 1 }
        return make(n)
    }

    // MARK: Documents

    private static func attributed(_ url: URL) throws -> NSAttributedString {
        do {
            return try NSAttributedString(url: url, options: [:], documentAttributes: nil)
        } catch {
            throw ConvertError("Couldn't read the document.")
        }
    }

    static func textDocument(_ url: URL, to out: URL, _ target: ConvertTarget) throws -> URL {
        let text = try attributed(url)
        let range = NSRange(location: 0, length: text.length)
        let type: NSAttributedString.DocumentType
        switch target {
        case .docx: type = .officeOpenXML
        case .rtf: type = .rtf
        case .html: type = .html
        default: type = .plain
        }
        var attrs: [NSAttributedString.DocumentAttributeKey: Any] = [.documentType: type]
        if type == .plain { attrs[.characterEncoding] = String.Encoding.utf8.rawValue }
        let data = try text.data(from: range, documentAttributes: attrs)
        try data.write(to: out)
        return out
    }

    /// Lays the document out on pages with 1-inch margins and prints it to a PDF. Main thread.
    static func textPDF(_ url: URL, to out: URL) throws -> URL {
        let text = try attributed(url)
        let info = pdfPrintInfo(to: out, margin: 72)
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.backgroundColor = .white
        view.textStorage?.setAttributedString(text)
        view.sizeToFit()
        let op = NSPrintOperation(view: view, printInfo: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        guard op.run(), FileManager.default.fileExists(atPath: out.path) else { throw ConvertError("Couldn't make the PDF.") }
        return out
    }

    static func pdfPrintInfo(to out: URL, margin: CGFloat, sideMargin: CGFloat? = nil) -> NSPrintInfo {
        let info = NSPrintInfo(dictionary: [NSPrintInfo.AttributeKey.jobSavingURL: out])
        info.paperSize = NSPrintInfo.shared.paperSize
        info.jobDisposition = .save
        info.topMargin = margin
        info.bottomMargin = margin
        info.leftMargin = sideMargin ?? margin
        info.rightMargin = sideMargin ?? margin
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = false
        return info
    }

    // MARK: Images

    static func image(_ url: URL, to out: URL, _ target: ConvertTarget) throws -> URL {
        if target == .pdf {
            guard let img = NSImage(contentsOf: url), let page = PDFPage(image: img) else { throw ConvertError("Couldn't read the image.") }
            let doc = PDFDocument()
            doc.insert(page, at: 0)
            guard doc.write(to: out) else { throw ConvertError("Couldn't save the PDF.") }
            return out
        }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              var cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw ConvertError("Couldn't read the image.") }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        let type: UTType
        switch target {
        case .png: type = .png
        case .heic: type = .heic
        case .tiff: type = .tiff
        default: type = .jpeg
        }
        // JPEG has no transparency: put see-through parts on white rather than black.
        if type == .jpeg, let flat = flattened(cg) { cg = flat }
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, type.identifier as CFString, 1, nil) else {
            throw ConvertError("This Mac can't write \(target.title) images.")
        }
        var options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.92]
        if let o = props[kCGImagePropertyOrientation] { options[kCGImagePropertyOrientation] = o }
        CGImageDestinationAddImage(dest, cg, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ConvertError("Couldn't save the image.") }
        return out
    }

    private static func flattened(_ cg: CGImage) -> CGImage? {
        switch cg.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return nil
        default: break
        }
        guard let ctx = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return ctx.makeImage()
    }

    // MARK: PDF

    static func fromPDF(_ url: URL, to out: URL, _ target: ConvertTarget) throws -> URL {
        guard let doc = PDFDocument(url: url) else { throw ConvertError("Couldn't open the PDF.") }
        guard !doc.isLocked else { throw ConvertError("This PDF needs a password.") }
        if target == .txt {
            try (doc.string ?? "").write(to: out, atomically: true, encoding: .utf8)
            return out
        }
        guard doc.pageCount > 0 else { throw ConvertError("The PDF has no pages.") }
        func save(_ page: PDFPage, to file: URL) throws {
            let box = page.bounds(for: .mediaBox)
            let rotated = page.rotation % 180 != 0
            let size = NSSize(width: (rotated ? box.height : box.width) * 2, height: (rotated ? box.width : box.height) * 2)
            let thumb = page.thumbnail(of: size, for: .mediaBox)
            guard let tiff = thumb.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let data = rep.representation(using: target == .png ? .png : .jpeg, properties: [.compressionFactor: 0.92])
            else { throw ConvertError("Couldn't draw the page.") }
            try data.write(to: file)
        }
        if doc.pageCount == 1 {
            try save(doc.page(at: 0)!, to: out)
            return out
        }
        // Several pages: a folder of pictures, one per page.
        let base = url.deletingPathExtension().lastPathComponent
        let dir = destination(for: url.deletingLastPathComponent().appendingPathComponent(base + " pages.pdf"), ext: "", folder: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            try save(page, to: dir.appendingPathComponent("\(base) \(i + 1)").appendingPathExtension(target.ext))
        }
        return dir
    }

    // MARK: Audio and video

    static func video(_ url: URL, to out: URL, _ target: ConvertTarget, _ finish: @escaping (Result<URL, Error>) -> Void) {
        let asset = AVURLAsset(url: url)
        if target == .m4a && !asset.tracks(withMediaType: .video).isEmpty && asset.tracks(withMediaType: .audio).isEmpty {
            return finish(.failure(ConvertError("This video has no sound.")))
        }
        let preset = target == .m4a ? AVAssetExportPresetAppleM4A : AVAssetExportPresetHighestQuality
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            return finish(.failure(ConvertError("This video can't be converted.")))
        }
        session.outputURL = out
        session.outputFileType = target == .m4a ? .m4a : (target == .mp4 ? .mp4 : .mov)
        session.shouldOptimizeForNetworkUse = true
        session.exportAsynchronously {
            if session.status == .completed { finish(.success(out)) }
            else { finish(.failure(ConvertError(session.error?.localizedDescription ?? "The export stopped."))) }
        }
    }

    static func audio(_ url: URL, to out: URL, _ target: ConvertTarget) throws -> URL {
        let args: [String]
        switch target {
        case .wav: args = ["-f", "WAVE", "-d", "LEI16"]
        case .aiff: args = ["-f", "AIFF", "-d", "BEI16"]
        default: args = ["-f", "m4af", "-d", "aac"]
        }
        let files = [url.path, out.path]
        if target == .m4a {
            // 256 kbps is too high for low sample rates (voice recordings, phone calls);
            // the encoder refuses it, so let it pick its own bitrate for those.
            do { try run("/usr/bin/afconvert", args + ["-b", "256000"] + files) }
            catch { try run("/usr/bin/afconvert", args + files) }
        } else {
            try run("/usr/bin/afconvert", args + files)
        }
        guard FileManager.default.fileExists(atPath: out.path) else { throw ConvertError("Couldn't convert the audio.") }
        return out
    }

    static func run(_ tool: String, _ args: [String], timeout: TimeInterval = 120) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        if p.isRunning { p.terminate(); throw ConvertError("It took too long.") }
        guard p.terminationStatus == 0 else { throw ConvertError("The converter failed.") }
    }
}

/// Word documents to PDF via the Mac's own Office renderer (what Quick Look shows when you
/// press Space in Finder): keeps fonts, colours, tables and pictures, then lays the result
/// out on real pages.
final class OfficePDF: NSObject, WKNavigationDelegate {
    private static var active: Set<OfficePDF> = []
    private let out: URL
    private let tmp: URL
    private let completion: (Result<URL, Error>) -> Void
    private var window: NSWindow?
    private var web: WKWebView?

    private init(out: URL, tmp: URL, completion: @escaping (Result<URL, Error>) -> Void) {
        self.out = out; self.tmp = tmp; self.completion = completion
    }

    static func render(_ url: URL, to out: URL, completion: @escaping (Result<URL, Error>) -> Void) {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("brim-convert-\(UUID().uuidString)")
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
                try Converter.run("/usr/bin/qlmanage", ["-p", "-o", tmp.path, url.path], timeout: 60)
                let html = tmp.appendingPathComponent(url.lastPathComponent + ".qlpreview/Preview.html")
                guard FileManager.default.fileExists(atPath: html.path) else { throw ConvertError("No preview.") }
                DispatchQueue.main.async {
                    let job = OfficePDF(out: out, tmp: tmp, completion: completion)
                    active.insert(job)
                    job.load(html)
                }
            } catch {
                try? FileManager.default.removeItem(at: tmp)
                completion(.failure(error))
            }
        }
    }

    private func load(_ html: URL) {
        let width = NSPrintInfo.shared.paperSize.width
        let frame = NSRect(x: 0, y: 0, width: width, height: 800)
        let web = WKWebView(frame: frame, configuration: WKWebViewConfiguration())
        web.navigationDelegate = self
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        self.web = web
        self.window = window
        web.loadFileURL(html, allowingReadAccessTo: html.deletingLastPathComponent())
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.finish(.failure(ConvertError("It took too long."))) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Quick Look draws each section as one tall "page" box with its own margins; print
        // margins take over so every printed page gets them, not just the first.
        let css = """
        html,body{margin:0!important;padding:0!important;background:#fff!important}
        body>div{padding-top:0!important;padding-bottom:0!important;min-height:0!important;margin:0 auto!important;box-shadow:none!important;border:0!important}
        """
        let js = "var s=document.createElement('style');s.textContent=`\(css)`;document.head.appendChild(s);true"
        webView.evaluateJavaScript(js) { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.print() }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }

    private func print() {
        guard let web, let window else { return }
        let info = Converter.pdfPrintInfo(to: out, margin: 54, sideMargin: 0)
        let op = web.printOperation(with: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        op.view?.frame = web.bounds
        op.runModal(for: window, delegate: self, didRun: #selector(printed(_:success:contextInfo:)), contextInfo: nil)
    }

    @objc private func printed(_ op: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        if success, let doc = PDFDocument(url: out), doc.pageCount > 0 {
            finish(.success(out))
        } else {
            try? FileManager.default.removeItem(at: out)
            finish(.failure(ConvertError("Couldn't make the PDF.")))
        }
    }

    private func finish(_ r: Result<URL, Error>) {
        guard Self.active.contains(self) else { return }
        Self.active.remove(self)
        web?.navigationDelegate = nil
        window?.close()
        try? FileManager.default.removeItem(at: tmp)
        completion(r)
    }
}
