import AppKit
import AVFoundation
import PDFKit
import UniformTypeIdentifiers

/// What a dropped file can be turned into. Everything runs on the Mac with built-in tools;
/// nothing is uploaded. Only formats macOS can really write are here (it has no MP3 writer).
enum ConvertTarget: String, CaseIterable, Identifiable {
    case jpeg, png, heic, tiff, gif, bmp, jp2, psd, tga, exr, icns, ico
    case pdf, docx, doc, odt, rtf, txt, html, webarchive
    case mp4, mov, m4v
    case m4a, wav, flac, alac, aiff, aac, caf, m4r, m4b, au
    var id: String { rawValue }

    enum Group: String, CaseIterable { case picture = "Pictures", document = "Documents", video = "Video", sound = "Sound" }

    var group: Group {
        switch self {
        case .jpeg, .png, .heic, .tiff, .gif, .bmp, .jp2, .psd, .tga, .exr, .icns, .ico: return .picture
        case .pdf, .docx, .doc, .odt, .rtf, .txt, .html, .webarchive: return .document
        case .mp4, .mov, .m4v: return .video
        case .m4a, .wav, .flac, .alac, .aiff, .aac, .caf, .m4r, .m4b, .au: return .sound
        }
    }

    var title: String {
        switch self {
        case .jp2: return "JPEG 2000"
        case .psd: return "Photoshop"
        case .icns: return "Mac icon"
        case .ico: return "Windows icon"
        case .docx: return "Word"
        case .doc: return "Word 97"
        case .odt: return "OpenDocument"
        case .txt: return "Text"
        case .html: return "Web page"
        case .webarchive: return "Web archive"
        case .alac: return "Apple Lossless"
        case .m4r: return "Ringtone"
        case .m4b: return "Audiobook"
        default: return rawValue.uppercased()
        }
    }

    var ext: String {
        switch self {
        case .jpeg: return "jpg"
        case .alac: return "m4a"
        default: return rawValue
        }
    }

    /// Formats that throw some of the sound away to be small.
    var isLossySound: Bool { [.m4a, .aac, .m4r, .m4b].contains(self) }
}

enum ConvertKind {
    case document, sheet, slides, pdf, image, video, audio

    var label: String {
        switch self {
        case .document: return "Document"
        case .sheet: return "Spreadsheet"
        case .slides: return "Slides"
        case .pdf: return "PDF"
        case .image: return "Image"
        case .video: return "Video"
        case .audio: return "Audio"
        }
    }

    /// Documents with fonts and a layout; every other kind of text is read as it is.
    static let richExtensions: Set<String> = ["doc", "docx", "odt", "rtf", "rtfd", "html", "htm", "webarchive"]
    private static let sheets: Set<String> = ["xls", "xlsx"], slideshows: Set<String> = ["ppt", "pptx"]
    /// Text files macOS doesn't know as text.
    private static let texts: Set<String> = ["md", "markdown", "text", "log", "srt", "vtt", "tex", "ini", "toml", "yaml", "yml", "conf"]

    init?(url: URL) {
        let ext = url.pathExtension.lowercased()
        if Self.richExtensions.contains(ext) || Self.texts.contains(ext) { self = .document; return }
        if Self.sheets.contains(ext) { self = .sheet; return }
        if Self.slideshows.contains(ext) { self = .slides; return }
        guard let type = UTType(filenameExtension: ext) ?? (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType) else { return nil }
        if type.conforms(to: .pdf) { self = .pdf }
        else if type.conforms(to: .image) { self = .image }
        else if type.conforms(to: .audio) { self = .audio }
        else if type.conforms(to: .movie) || type.conforms(to: .video) { self = .video }
        else if type.conforms(to: .text) { self = .document }
        else { return nil }
    }

    private static let stills = ConvertTarget.allCases.filter { $0.group == .picture }
    private static let sounds = ConvertTarget.allCases.filter { $0.group == .sound }
    private static let documents = ConvertTarget.allCases.filter { $0.group == .document }

    /// `moving`: a GIF (or similar) with several frames, which can become a video.
    func targets(moving: Bool = false) -> [ConvertTarget] {
        switch self {
        case .document: return Self.documents + [.jpeg, .png]
        case .sheet, .slides: return [.pdf, .jpeg, .png, .tiff]
        case .pdf: return [.jpeg, .png, .heic, .tiff, .docx, .doc, .odt, .rtf, .txt, .html]
        case .image: return Self.stills + [.pdf, .txt] + (moving ? [.mp4, .mov] : [])
        case .video: return [.mp4, .mov, .m4v, .gif] + Self.sounds
        case .audio: return Self.sounds
        }
    }
}

struct ConvertError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ m: String) { message = m }
}

/// One drop onto the Convert zone: the files (of any kinds), the chosen formats, and how it's going.
final class ConvertSession: ObservableObject, Identifiable {
    struct File { let url: URL; let kind: ConvertKind; let targets: [ConvertTarget] }

    /// Something a conversion loses, and the formats that lose it.
    struct Loss: Equatable, Identifiable {
        var titles: [String]
        let what: String
        var id: String { what }
    }

    enum State: Equatable {
        case choose
        /// Finding out whether anything would be lost.
        case checking
        case confirm([Loss])
        case working(done: Int, of: Int)
        case done([URL], failures: [String])
        case failed(String)
    }

    let items: [File]
    @Published private(set) var state: State = .choose
    @Published private(set) var chosen: Set<ConvertTarget> = []

    init?(urls: [URL]) {
        items = urls.compactMap { url in
            guard let kind = ConvertKind(url: url) else { return nil }
            let ext = url.pathExtension.lowercased()
            let same = ["jpeg": "jpg", "tif": "tiff", "htm": "html", "text": "txt", "aif": "aiff", "j2k": "jp2"][ext] ?? ext
            let moving = kind == .image && Converter.frameCount(url) > 1 && ["gif", "png", "webp", "heics"].contains(ext)
            // Not the format it already is. (An M4A can hold either kind of sound, so Apple Lossless stays.)
            return File(url: url, kind: kind, targets: kind.targets(moving: moving).filter { $0.ext != same || $0 == .alac })
        }
        if items.isEmpty { return nil }
    }

    var files: [URL] { items.map(\.url) }

    /// Every format at least one of the files can become.
    var targets: [ConvertTarget] {
        let all = Set(items.flatMap(\.targets))
        return ConvertTarget.allCases.filter(all.contains)
    }

    private var jobs: [(file: File, target: ConvertTarget)] {
        items.flatMap { f in ConvertTarget.allCases.filter { chosen.contains($0) && f.targets.contains($0) }.map { (f, $0) } }
    }

    /// How many new files the choice makes.
    var count: Int { jobs.count }

    var isWorking: Bool {
        switch state {
        case .working, .checking: return true
        default: return false
        }
    }

    func toggle(_ t: ConvertTarget) {
        guard state == .choose else { return }
        if chosen.remove(t) == nil { chosen.insert(t) }
    }

    /// Back to the formats; the choice stays when a warning was cancelled.
    func reset() {
        if case .confirm = state {} else { chosen = [] }
        state = .choose
    }

    /// Starts, or first says what would be lost.
    func start() {
        guard state == .choose, !chosen.isEmpty else { return }
        state = .checking
        let jobs = jobs
        DispatchQueue.global(qos: .userInitiated).async {
            var losses: [Loss] = []
            for j in jobs {
                guard let what = Converter.loss(j.file.url, j.file.kind, to: j.target) else { continue }
                if let i = losses.firstIndex(where: { $0.what == what }) {
                    if !losses[i].titles.contains(j.target.title) { losses[i].titles.append(j.target.title) }
                } else { losses.append(Loss(titles: [j.target.title], what: what)) }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.state == .checking else { return }
                if losses.isEmpty { self.run() } else { self.state = .confirm(losses) }
            }
        }
    }

    /// Go ahead after the warning.
    func proceed() { if case .confirm = state { run() } }

    private func run() {
        var queue = jobs, saved: [URL] = [], failures: [String] = []
        let all = queue.count
        state = .working(done: 0, of: all)
        func next() {
            guard !queue.isEmpty else {
                state = saved.isEmpty ? .failed(failures.first ?? "Nothing to convert.") : .done(saved, failures: failures)
                return
            }
            let j = queue.removeFirst()
            Converter.convert(j.file.url, to: j.target) { [weak self] result in
                guard let self else { return }
                switch result {
                case .success(let out): saved.append(out)
                // One bad file doesn't stop the rest.
                case .failure(let e): failures.append("\(j.file.url.lastPathComponent): \(e.localizedDescription)")
                }
                self.state = .working(done: all - queue.count, of: all)
                next()
            }
        }
        next()
    }
}
