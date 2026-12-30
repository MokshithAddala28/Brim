import AppKit
import AVFoundation
import PDFKit
import Vision
import UniformTypeIdentifiers
import WebKit

enum Converter {
    /// Converts one file; `completion` is called on the main thread with the new file
    /// (or folder, for a many-page PDF turned into pictures).
    static func convert(_ url: URL, to target: ConvertTarget, completion: @escaping (Result<URL, Error>) -> Void) {
        guard let kind = ConvertKind(url: url) else {
            return DispatchQueue.main.async { completion(.failure(ConvertError("Brim can't convert this kind of file."))) }
        }
        let out = destination(for: url, ext: target.ext)
        let finish: (Result<URL, Error>) -> Void = { r in
            // Nothing was there before, so a half-written file can only be ours.
            if case .failure = r { try? FileManager.default.removeItem(at: out) }
            DispatchQueue.main.async { completion(r) }
        }
        func later(_ work: @escaping () throws -> URL) {
            DispatchQueue.global(qos: .userInitiated).async { finish(Result { try work() }) }
        }
        switch kind {
        case .document, .sheet, .slides:
            if target == .pdf { return pages(url, kind, to: out, finish) }
            if target.group == .picture {
                // Laid out on pages first, then drawn.
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("brim-pages-\(UUID().uuidString).pdf")
                return pages(url, kind, to: tmp) { r in
                    DispatchQueue.global(qos: .userInitiated).async {
                        defer { try? FileManager.default.removeItem(at: tmp) }
                        finish(Result { try fromPDF(r.get(), to: out, target, original: url) })
                    }
                }
            }
            // Web pages can only be read on the main thread.
            if ["html", "htm", "webarchive"].contains(url.pathExtension.lowercased()) {
                DispatchQueue.main.async { finish(Result { try textDocument(attributed(url), to: out, target) }) }
            } else { later { try textDocument(attributed(url), to: out, target) } }
        case .image:
            if target.group == .video { return movie(fromFrames: url, to: out, target, finish) }
            later { try image(url, to: out, target) }
        case .pdf: later { try fromPDF(url, to: out, target, original: url) }
        case .video:
            if target == .gif { later { try gif(url, to: out) } }
            else if target.group == .video || target == .m4a { video(url, to: out, target, finish) }
            else { later { try audio(url, to: out, target) } }
        case .audio: later { try audio(url, to: out, target) }
        }
    }

    /// Any document as a PDF.
    private static func pages(_ url: URL, _ kind: ConvertKind, to out: URL, _ finish: @escaping (Result<URL, Error>) -> Void) {
        let plain = { DispatchQueue.main.async { finish(Result { try textPDF(url, to: out) }) } }
        guard kind != .document || ["doc", "docx"].contains(url.pathExtension.lowercased()) else { return plain() }
        OfficePDF.render(url, kind, to: out) { r in
            // Quick Look couldn't lay a Word document out: fall back to the text engine.
            if case .failure = r, kind == .document { plain() } else { finish(r) }
        }
    }

    // MARK: What gets lost

    /// What this conversion loses, in a few words; nil if nothing. Reads the file, so not on the main thread.
    static func loss(_ url: URL, _ kind: ConvertKind, to target: ConvertTarget) -> String? {
        let ext = url.pathExtension.lowercased()
        switch kind {
        case .document:
            if target == .jpeg { return "text gets slightly softer" }
            guard target.group == .document, target != .pdf, ConvertKind.richExtensions.contains(ext) else { return nil }
            if target == .txt { return "keeps only the words" }
            return ext == "rtf" ? nil : "pictures and some layout may be left out"
        case .sheet, .slides: return target == .jpeg ? "text gets slightly softer" : nil
        case .pdf:
            if target == .jpeg || target == .heic { return "text gets slightly softer" }
            return target.group == .document ? "keeps the words, not the layout or pictures" : nil
        case .image:
            if target.group == .video { return "colours get slightly softer" }
            guard target.group == .picture || target == .pdf else { return nil }
            let info = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
            if frameCount(url) > 1, target != .gif || !isMoving(url) { return "keeps only the first frame" }
            switch target {
            case .jpeg: return info[kCGImagePropertyHasAlpha] as? Bool == true ? "loses a little detail, clear areas turn white" : "loses a little detail"
            case .heic: return "loses a little detail"
            case .gif: return "keeps only 256 colours"
            case .icns, .ico:
                let side = max(info[kCGImagePropertyPixelWidth] as? Int ?? 0, info[kCGImagePropertyPixelHeight] as? Int ?? 0)
                return side > iconSide(target) ? "shrinks to \(iconSide(target)) pixels" : nil
            case .bmp, .tga: return (info[kCGImagePropertyDepth] as? Int ?? 8) > 8 ? "keeps fewer shades of colour" : nil
            default: return nil
            }
        case .video:
            if target == .gif { return "no sound, fewer colours, one minute at most" }
            if target.group == .video { return canCopy(AVURLAsset(url: url), as: target) ? nil : "the picture is compressed again" }
            if target == .m4a { return canCopy(soundOnly(url), as: target) ? nil : "may sound a little worse" }
            return target.isLossySound ? "may sound a little worse" : nil
        case .audio:
            guard target.isLossySound else { return nil }
            return "may sound a little worse"
        }
    }

    // MARK: Where results go

    /// Next to the original as "Name.ext" (or "Name 2.ext"…); Downloads if that folder is read-only.
    static func destination(for url: URL, ext: String, folder: Bool = false) -> URL {
        var dir = url.deletingLastPathComponent()
        // Not next to Brim's own copy of something dropped from another app, where nobody would find it.
        if Shelf.owns(url) || !FileManager.default.isWritableFile(atPath: dir.path) {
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

    /// A font other apps know; the system font only works on Macs.
    private static let plainFont: [NSAttributedString.Key: Any] = [.font: NSFont(name: "Helvetica", size: 12) ?? .systemFont(ofSize: 12)]

    static func attributed(_ url: URL) throws -> NSAttributedString {
        if !ConvertKind.richExtensions.contains(url.pathExtension.lowercased()) {
            var found = String.Encoding.utf8
            guard let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, usedEncoding: &found))
                    ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else { throw ConvertError("Couldn't read the text.") }
            return NSAttributedString(string: text, attributes: plainFont)
        }
        do {
            return try NSAttributedString(url: url, options: [:], documentAttributes: nil)
        } catch {
            throw ConvertError("Couldn't read the document.")
        }
    }

    static func textDocument(_ text: NSAttributedString, to out: URL, _ target: ConvertTarget) throws -> URL {
        let type: NSAttributedString.DocumentType
        switch target {
        case .docx: type = .officeOpenXML
        case .doc: type = .docFormat
        case .odt: type = .openDocument
        case .rtf: type = .rtf
        case .html: type = .html
        case .webarchive: type = .webArchive
        default: type = .plain
        }
        var attrs: [NSAttributedString.DocumentAttributeKey: Any] = [.documentType: type]
        if type == .plain { attrs[.characterEncoding] = String.Encoding.utf8.rawValue }
        try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: attrs).write(to: out)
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
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw ConvertError("Couldn't read the image.") }
        let turn = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])?[kCGImagePropertyOrientation] as? UInt32
        if target == .txt {
            let text = try words(in: cg, turn.flatMap(CGImagePropertyOrientation.init) ?? .up)
            guard !text.isEmpty else { throw ConvertError("No text found in the picture.") }
            try text.write(to: out, atomically: true, encoding: .utf8)
            return out
        }
        if target == .gif, isMoving(url) { try animation(src, to: out) } else { try save(cg, orientation: turn, to: out, target) }
        return out
    }

    private static func save(_ image: CGImage, orientation: UInt32? = nil, to out: URL, _ target: ConvertTarget) throws {
        var cg = image, turn = orientation
        let type: UTType?
        switch target {
        case .png: type = .png
        case .heic: type = .heic
        case .tiff: type = .tiff
        case .gif: type = .gif
        case .bmp: type = .bmp
        case .icns: type = .icns
        case .ico: type = .ico
        case .jp2: type = UTType("public.jpeg-2000")
        case .psd: type = UTType("com.adobe.photoshop-image")
        case .tga: type = UTType("com.truevision.tga-image")
        case .exr: type = UTType("com.ilm.openexr-image")
        default: type = .jpeg
        }
        // JPEG has no transparency: put see-through parts on white rather than black.
        if target == .jpeg, let flat = flattened(cg) { cg = flat }
        // Only these keep a "this way up" note; for the rest the picture itself is turned.
        if ![.jpeg, .heic, .tiff, .png].contains(target), let t = turn, t != 1 { cg = upright(cg, t) ?? cg; turn = nil }
        let icons = target == .icns || target == .ico ? icons(cg, target) : []
        guard let type, let dest = CGImageDestinationCreateWithURL(out as CFURL, type.identifier as CFString, max(1, icons.count), nil) else {
            throw ConvertError("This Mac can't write \(target.title) images.")
        }
        // JPEG 2000 at full quality loses nothing.
        var options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: target == .jp2 ? 1 : 0.92]
        if let turn { options[kCGImagePropertyOrientation] = turn }
        for i in icons {
            // macOS keeps 1024 pixels as "512, for sharp screens".
            let dpi = i.width == 1024 ? 144 : 72
            CGImageDestinationAddImage(dest, i, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        }
        if icons.isEmpty { CGImageDestinationAddImage(dest, cg, options as CFDictionary) }
        guard CGImageDestinationFinalize(dest) else { throw ConvertError("Couldn't save the image.") }
    }

    /// Every frame, each for as long as it was shown.
    private static func animation(_ src: CGImageSource, to out: URL) throws {
        let n = CGImageSourceGetCount(src)
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString, n, nil) else { throw ConvertError("Couldn't make the GIF.") }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for i in 0..<n {
            autoreleasepool {
                guard let cg = CGImageSourceCreateImageAtIndex(src, i, nil) else { return }
                CGImageDestinationAddImage(dest, cg, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay(src, i)]] as CFDictionary)
            }
        }
        guard CGImageDestinationFinalize(dest) else { throw ConvertError("Couldn't save the GIF.") }
    }

    /// A moving picture; other files with several pictures hold pages or sizes.
    static func isMoving(_ url: URL) -> Bool {
        ["gif", "png", "webp", "heics"].contains(url.pathExtension.lowercased()) && frameCount(url) > 1
    }

    static func frameCount(_ url: URL) -> Int { CGImageSourceCreateWithURL(url as CFURL, nil).map(CGImageSourceGetCount) ?? 0 }

    /// The largest icon each format holds.
    static func iconSide(_ t: ConvertTarget) -> Int { t == .ico ? 256 : 1024 }

    /// Every size an icon file holds, largest first, up to the picture's own; each fitted into a see-through square.
    private static func icons(_ cg: CGImage, _ target: ConvertTarget) -> [CGImage] {
        let most = max(cg.width, cg.height)
        let all = target == .ico ? [256, 128, 48, 32, 16] : [1024, 512, 256, 128, 32, 16]
        // The smallest size that holds the whole picture, and everything below it.
        let top = all.last { $0 >= most } ?? all[0]
        return all.filter { $0 <= top }.compactMap { side in
            let f = min(1, CGFloat(side) / CGFloat(most)), w = CGFloat(cg.width) * f, h = CGFloat(cg.height) * f
            let c = canvas(side, side)
            c?.draw(cg, in: CGRect(x: (CGFloat(side) - w) / 2, y: (CGFloat(side) - h) / 2, width: w, height: h))
            return c?.makeImage()
        }
    }

    private static func upright(_ cg: CGImage, _ turn: UInt32) -> CGImage? {
        let i = CIImage(cgImage: cg).oriented(forExifOrientation: Int32(turn))
        return CIContext().createCGImage(i, from: i.extent)
    }

    private static func canvas(_ w: Int, _ h: Int) -> CGContext? {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        c?.interpolationQuality = .high
        return c
    }

    /// The text in a picture, read on this Mac.
    private static func words(in cg: CGImage, _ turn: CGImagePropertyOrientation = .up) throws -> String {
        let ask = VNRecognizeTextRequest()
        ask.recognitionLevel = .accurate
        ask.automaticallyDetectsLanguage = true
        do { try VNImageRequestHandler(cgImage: cg, orientation: turn).perform([ask]) } catch {
            // The accurate reader doesn't run on every Mac; the simpler one does.
            ask.recognitionLevel = .fast
            try VNImageRequestHandler(cgImage: cg, orientation: turn).perform([ask])
        }
        return (ask.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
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

    /// `original` names the results when the PDF is only a step on the way.
    static func fromPDF(_ url: URL, to out: URL, _ target: ConvertTarget, original: URL) throws -> URL {
        guard let doc = PDFDocument(url: url) else { throw ConvertError("Couldn't open the PDF.") }
        guard !doc.isLocked else { throw ConvertError("This PDF needs a password.") }
        guard doc.pageCount > 0 else { throw ConvertError("The PDF has no pages.") }
        let pages = (0..<doc.pageCount).compactMap(doc.page)
        func draw(_ page: PDFPage) throws -> CGImage {
            let box = page.bounds(for: .mediaBox)
            let rotated = page.rotation % 180 != 0
            let size = NSSize(width: (rotated ? box.height : box.width) * 2, height: (rotated ? box.width : box.height) * 2)
            guard let cg = page.thumbnail(of: size, for: .mediaBox).cgImage(forProposedRect: nil, context: nil, hints: nil)
            else { throw ConvertError("Couldn't draw the page.") }
            return cg
        }
        if target.group == .document {
            let text = NSMutableAttributedString()
            for page in pages {
                if text.length > 0 { text.append(NSAttributedString(string: "\n")) }
                if let t = page.attributedString, !t.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text.append(t) }
                // A scan has no text of its own, so read it off the page.
                else { text.append(NSAttributedString(string: try words(in: draw(page)), attributes: plainFont)) }
            }
            guard !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ConvertError("No text found in the PDF.") }
            return try textDocument(text, to: out, target)
        }
        if pages.count == 1 {
            try save(draw(pages[0]), to: out, target)
            return out
        }
        // Several pages: a folder of pictures, one per page.
        let base = original.deletingPathExtension().lastPathComponent
        let dir = destination(for: original.deletingLastPathComponent().appendingPathComponent(base + " pages.pdf"), ext: "", folder: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            for (i, page) in pages.enumerated() {
                try autoreleasepool { try save(draw(page), to: dir.appendingPathComponent("\(base) \(i + 1)").appendingPathExtension(target.ext), target) }
            }
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
        return dir
    }

    // MARK: Audio and video

    private static func fileType(_ t: ConvertTarget) -> AVFileType {
        switch t {
        case .mp4: return .mp4
        case .m4v: return .m4v
        case .m4a: return .m4a
        default: return .mov
        }
    }

    /// Whether the picture and sound can move over untouched, which loses nothing. Not on the main thread.
    private static func canCopy(_ asset: AVAsset, as target: ConvertTarget) -> Bool {
        let wait = DispatchSemaphore(value: 0)
        var yes = false
        AVAssetExportSession.determineCompatibility(ofExportPreset: AVAssetExportPresetPassthrough, with: asset, outputFileType: fileType(target)) { yes = $0; wait.signal() }
        return wait.wait(timeout: .now() + 10) == .success && yes
    }

    private static func soundOnly(_ url: URL) -> AVAsset {
        let asset = AVURLAsset(url: url), only = AVMutableComposition()
        for t in asset.tracks(withMediaType: .audio) {
            try? only.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)?.insertTimeRange(t.timeRange, of: t, at: t.timeRange.start)
        }
        return only
    }

    static func video(_ url: URL, to out: URL, _ target: ConvertTarget, _ finish: @escaping (Result<URL, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let file = AVURLAsset(url: url)
            guard !file.tracks.isEmpty else { return finish(.failure(ConvertError("macOS can't open this kind of video."))) }
            if target == .m4a && file.tracks(withMediaType: .audio).isEmpty { return finish(.failure(ConvertError("This video has no sound."))) }
            let asset = target == .m4a ? soundOnly(url) : file
            func export(_ preset: String, orElse: (() -> Void)?) {
                guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
                    if let orElse { return orElse() }
                    return finish(.failure(ConvertError("This video can't be converted.")))
                }
                session.outputURL = out
                session.outputFileType = fileType(target)
                session.shouldOptimizeForNetworkUse = true
                session.exportAsynchronously {
                    if session.status == .completed { return finish(.success(out)) }
                    try? FileManager.default.removeItem(at: out)
                    if let orElse { return orElse() }
                    finish(.failure(ConvertError(session.error?.localizedDescription ?? "The export stopped.")))
                }
            }
            let again = { export(target == .m4a ? AVAssetExportPresetAppleM4A : AVAssetExportPresetHighestQuality, orElse: nil) }
            if canCopy(asset, as: target) { export(AVAssetExportPresetPassthrough, orElse: again) } else { again() }
        }
    }

    /// 12 frames a second, 640 points at most, the first minute.
    private static func gif(_ url: URL, to out: URL) throws -> URL {
        let asset = AVURLAsset(url: url)
        guard !asset.tracks(withMediaType: .video).isEmpty else { throw ConvertError("macOS can't open this kind of video.") }
        let maker = AVAssetImageGenerator(asset: asset)
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 640, height: 640)
        maker.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 24)
        maker.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 24)
        let n = max(1, Int(min(asset.duration.seconds, 60) * 12))
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString, n, nil) else { throw ConvertError("Couldn't make the GIF.") }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let each = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / 12]] as CFDictionary
        var last: CGImage?
        for i in 0..<n {
            try autoreleasepool {
                // A frame that can't be read repeats the one before it, so the timing stays right.
                last = (try? maker.copyCGImage(at: CMTime(value: CMTimeValue(i), timescale: 12), actualTime: nil)) ?? last
                guard let last else { throw ConvertError("Couldn't read the video.") }
                CGImageDestinationAddImage(dest, last, each)
            }
        }
        guard CGImageDestinationFinalize(dest) else { throw ConvertError("Couldn't save the GIF.") }
        return out
    }

    /// A moving picture (GIF and the like) as a video.
    private static func movie(fromFrames url: URL, to out: URL, _ target: ConvertTarget, _ finish: @escaping (Result<URL, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let first = CGImageSourceCreateImageAtIndex(src, 0, nil),
                  let writer = try? AVAssetWriter(outputURL: out, fileType: fileType(target)) else { return finish(.failure(ConvertError("Couldn't read the picture."))) }
            // Video sizes have to be even.
            let w = max(2, first.width / 2 * 2), h = max(2, first.height / 2 * 2)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
            let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
            writer.add(input)
            guard writer.startWriting() else { return finish(.failure(ConvertError("This picture can't become a video."))) }
            writer.startSession(atSourceTime: .zero)
            var at = 0.0
            for i in 0..<CGImageSourceGetCount(src) {
                autoreleasepool {
                    while !input.isReadyForMoreMediaData, writer.status == .writing { usleep(2000) }
                    var made: CVPixelBuffer?
                    guard let cg = CGImageSourceCreateImageAtIndex(src, i, nil), let pool = frames.pixelBufferPool,
                          CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let pb = made else { return }
                    CVPixelBufferLockBaseAddress(pb, [])
                    let c = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
                    c?.setFillColor(.white)
                    c?.fill(CGRect(x: 0, y: 0, width: w, height: h))
                    c?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                    CVPixelBufferUnlockBaseAddress(pb, [])
                    frames.append(pb, withPresentationTime: CMTime(seconds: at, preferredTimescale: 600))
                    at += delay(src, i)
                }
            }
            input.markAsFinished()
            writer.endSession(atSourceTime: CMTime(seconds: at, preferredTimescale: 600))
            writer.finishWriting {
                finish(writer.status == .completed ? .success(out) : .failure(ConvertError(writer.error?.localizedDescription ?? "Couldn't make the video.")))
            }
        }
    }

    /// How long a frame stays on screen.
    private static func delay(_ src: CGImageSource, _ i: Int) -> Double {
        let p = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [String: Any] ?? [:]
        for case let d as [String: Any] in p.values {
            if let t = (d["UnclampedDelayTime"] ?? d["DelayTime"]) as? Double, t > 0.01 { return t }
        }
        return 0.1
    }

    /// Any sound, or the sound of a video.
    static func audio(_ url: URL, to out: URL, _ target: ConvertTarget) throws -> URL {
        // As fine as the original: 24-bit recordings stay 24-bit.
        let format = (try? AVAudioFile(forReading: url))?.fileFormat
        let f = withExtendedLifetime(format) { format?.streamDescription.pointee }
        let pcm = f?.mFormatID == kAudioFormatLinearPCM
        let float = pcm && f!.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let bits = pcm ? Int(f!.mBitsPerChannel) : [2: 20, 3: 24, 4: 32][f?.mFormatFlags ?? 0] ?? 16
        let fine = float ? "F32" : bits > 24 ? "I32" : bits > 16 ? "I24" : "I16"
        let args: [String]
        switch target {
        case .wav: args = ["-f", "WAVE", "-d", "LE" + fine]
        case .aiff: args = ["-f", "AIFF", "-d", "BE" + (float ? "I32" : fine)] // AIFF has no fractions
        case .au: args = ["-f", "NeXT", "-d", "BE" + fine]
        case .caf: args = ["-f", "caff", "-d", "LE" + fine]
        case .flac: args = ["-f", "flac", "-d", "flac"]
        case .alac: args = ["-f", "m4af", "-d", "alac"]
        case .aac: args = ["-f", "adts", "-d", "aac"]
        case .m4b: args = ["-f", "m4bf", "-d", "aac"]
        default: args = ["-f", "m4af", "-d", "aac"]
        }
        let files = [url.path, out.path]
        do {
            if target.isLossySound {
                // 256 kbps is too high for low sample rates (voice recordings, phone calls);
                // the encoder refuses it, so let it pick its own bitrate for those.
                do { try run("/usr/bin/afconvert", args + ["-b", "256000"] + files) }
                catch { try run("/usr/bin/afconvert", args + files) }
            } else {
                try run("/usr/bin/afconvert", args + files)
            }
        } catch {
            let asset = AVURLAsset(url: url)
            if !asset.tracks(withMediaType: .video).isEmpty, asset.tracks(withMediaType: .audio).isEmpty { throw ConvertError("This video has no sound.") }
            throw error
        }
        guard FileManager.default.fileExists(atPath: out.path) else { throw ConvertError("Couldn't convert the audio.") }
        return out
    }

    static func run(_ tool: String, _ args: [String], timeout: TimeInterval = 600) throws {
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

/// Word, Excel and PowerPoint files to PDF via the Mac's own Office renderer (what Quick Look shows when you
/// press Space in Finder): keeps fonts, colours, tables and pictures, then lays the result
/// out on real pages.
final class OfficePDF: NSObject, WKNavigationDelegate {
    private static var active: Set<OfficePDF> = []
    private let out: URL
    private let tmp: URL
    private let kind: ConvertKind
    /// The pages to load: one, or one per sheet of a workbook.
    private var parts: [URL]
    private var made = PDFDocument()
    /// How far the widest table reaches.
    private var width = 0.0
    private let completion: (Result<URL, Error>) -> Void
    private var window: NSWindow?
    private var web: WKWebView?

    private init(out: URL, tmp: URL, kind: ConvertKind, parts: [URL], completion: @escaping (Result<URL, Error>) -> Void) {
        self.out = out; self.tmp = tmp; self.kind = kind; self.parts = parts; self.completion = completion
    }

    static func render(_ url: URL, _ kind: ConvertKind, to out: URL, completion: @escaping (Result<URL, Error>) -> Void) {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("brim-convert-\(UUID().uuidString)")
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
                try Converter.run("/usr/bin/qlmanage", ["-p", "-o", tmp.path, url.path], timeout: 60)
                let html = tmp.appendingPathComponent(url.lastPathComponent + ".qlpreview/Preview.html")
                guard FileManager.default.fileExists(atPath: html.path) else { throw ConvertError("No preview.") }
                let parts = kind == .sheet ? sheets(html) : [html]
                DispatchQueue.main.async {
                    let job = OfficePDF(out: out, tmp: tmp, kind: kind, parts: parts, completion: completion)
                    active.insert(job)
                    job.load()
                }
            } catch {
                try? FileManager.default.removeItem(at: tmp)
                completion(.failure(error))
            }
        }
    }

    /// A workbook with several sheets is a page of tabs, each a file of its own.
    private static func sheets(_ html: URL) -> [URL] {
        guard let text = try? String(contentsOf: html, encoding: .utf8), let find = try? NSRegularExpression(pattern: "<a href=\"(Attachment[0-9]+\\.html)\"") else { return [html] }
        let names = find.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
        return names.isEmpty ? [html] : names.map { html.deletingLastPathComponent().appendingPathComponent($0) }
    }

    private func load() {
        let frame = NSRect(x: 0, y: 0, width: NSPrintInfo.shared.paperSize.width, height: 800)
        let web = WKWebView(frame: frame, configuration: WKWebViewConfiguration())
        web.navigationDelegate = self
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        self.web = web
        self.window = window
        next()
        let limit = 30 + 5 * Double(parts.count)
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { [weak self] in self?.finish(.failure(ConvertError("It took too long."))) }
    }

    private func next() {
        guard !parts.isEmpty else {
            finish(made.pageCount > 0 && made.write(to: out) ? .success(out) : .failure(ConvertError("Couldn't make the PDF.")))
            return
        }
        let html = parts.removeFirst()
        web?.loadFileURL(html, allowingReadAccessTo: html.deletingLastPathComponent())
    }

    /// Each slide becomes a page of its own, the size of the slide.
    private func printSlides() {
        let find = "Array.from(document.querySelectorAll('div.slide')).map(s=>{const r=s.getBoundingClientRect();return [r.left+scrollX,r.top+scrollY,r.width,r.height]})"
        web?.evaluateJavaScript(find) { [weak self] r, _ in
            let boxes = (r as? [[Double]] ?? []).filter { $0.count == 4 && $0[2] > 1 && $0[3] > 1 }
            func add(_ i: Int) {
                guard let self, let web = self.web else { return }
                guard i < boxes.count else { return self.next() }
                let c = WKPDFConfiguration()
                c.rect = CGRect(x: boxes[i][0], y: boxes[i][1], width: boxes[i][2], height: boxes[i][3])
                web.createPDF(configuration: c) { r in
                    if case .success(let d) = r, let p = PDFDocument(data: d)?.page(at: 0) { self.made.insert(p, at: self.made.pageCount) }
                    add(i + 1)
                }
            }
            add(0)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Quick Look draws each section as one tall "page" box with its own margins; print
        // margins take over so every printed page gets them, not just the first.
        let css = """
        html,body{margin:0!important;padding:0!important;background:#fff!important}
        div.slide{box-shadow:none!important;-webkit-box-shadow:none!important}
        body>div:not(.slide){padding-top:0!important;padding-bottom:0!important;min-height:0!important;margin:0 auto!important;box-shadow:none!important;border:0!important}
        """
        let js = "var s=document.createElement('style');s.textContent=`\(css)`;document.head.appendChild(s);Math.max(0,...Array.from(document.querySelectorAll('table')).map(t=>t.getBoundingClientRect().right))"
        webView.evaluateJavaScript(js) { [weak self] width, _ in
            self?.width = width as? Double ?? 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.kind == .slides ? self?.printSlides() : self?.print() }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }

    private func print() {
        guard let web, let window else { return }
        // Word pages bring their own side margins; sheets have none.
        let part = tmp.appendingPathComponent("part.pdf")
        try? FileManager.default.removeItem(at: part)
        let info = Converter.pdfPrintInfo(to: part, margin: 54, sideMargin: kind == .sheet ? 36 : 0)
        if kind == .sheet, width > info.paperSize.width - 72 {
            // A wide sheet gets a wider page; on a normal one WebKit cuts off the last columns.
            info.paperSize = NSSize(width: ceil(width) + 80, height: max(info.paperSize.width, ceil((width + 80) * 0.75)))
            web.frame.size.width = info.paperSize.width
        }
        let op = web.printOperation(with: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        op.view?.frame = web.bounds
        op.runModal(for: window, delegate: self, didRun: #selector(printed(_:success:contextInfo:)), contextInfo: nil)
    }

    @objc private func printed(_ op: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        // Up to macOS 15 this arrives on a thread of its own, where touching a window crashes.
        guard Thread.isMainThread else { return DispatchQueue.main.async { self.printed(op, success: success, contextInfo: nil) } }
        // Read into memory, because the next sheet uses the same file.
        guard success, let d = try? Data(contentsOf: tmp.appendingPathComponent("part.pdf")), let doc = PDFDocument(data: d) else {
            return finish(.failure(ConvertError("Couldn't make the PDF.")))
        }
        for i in 0..<doc.pageCount { doc.page(at: i).map { made.insert($0, at: made.pageCount) } }
        next()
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
