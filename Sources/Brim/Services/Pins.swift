import AppKit

/// Notes you jot down and copied things you pin. The history forgets; these stay on this Mac until you remove them.
final class Pins: ObservableObject {
    struct Pin: Identifiable, Codable, Equatable {
        var id = UUID()
        var text: String
        var paths: [String] = []
        /// A picture's file, in Brim's own folder.
        var picture: String?
        /// Typed here rather than copied.
        var isNote = false
    }

    @Published private(set) var all: [Pin] = []
    /// The note being changed; its words are back in the field.
    @Published private(set) var editing: UUID?
    @Published var draft = ""

    private let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(SelfTest.isActive ? "Brim/Pins-selftest" : "Brim/Pins")
    private var file: URL { folder.appendingPathComponent("pins.json") }

    init() {
        if let d = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Pin].self, from: d) { all = saved }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(all).write(to: file, options: .atomic)
    }

    // MARK: Notes

    func note(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        all.insert(Pin(text: t, isNote: true), at: 0)
        save()
    }

    /// The field's Return key.
    func saveDraft() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = editing, let i = all.firstIndex(where: { $0.id == id }) {
            if !t.isEmpty { items[id] = nil; all[i].text = t; save() }
        } else {
            note(t)
        }
        editing = nil
        draft = ""
    }

    func edit(_ p: Pin) { editing = p.id; draft = p.text }
    func stopEditing() { editing = nil; draft = "" }

    // MARK: Pins

    func isPinned(_ i: ClipboardHistory.Item) -> Bool { match(i) != nil }

    private func match(_ i: ClipboardHistory.Item) -> Pin? {
        // A picture's label is only its size, so it can't tell two apart.
        i.kind == .image ? nil : all.first { $0.text == i.text && $0.paths == i.urls.map(\.path) && $0.picture == nil }
    }

    func toggle(_ i: ClipboardHistory.Item) {
        if let p = match(i) { remove(p); return }
        var p = Pin(text: i.text, paths: i.urls.map(\.path))
        if i.kind == .image {
            guard let png = i.image?.tiffRepresentation.flatMap({ NSBitmapImageRep(data: $0) })?.representation(using: .png, properties: [:]) else { return }
            let name = p.id.uuidString + ".png"
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard (try? png.write(to: folder.appendingPathComponent(name))) != nil else { return }
            p.picture = name
        }
        // The same picture, so copying it doesn't add it to the history again.
        if i.kind == .image { items[p.id] = .init(kind: .image, text: i.text, image: i.image, digest: i.digest, date: Date()) }
        all.insert(p, at: 0)
        save()
    }

    func remove(_ p: Pin) {
        all.removeAll { $0.id == p.id }
        items[p.id] = nil
        if editing == p.id { stopEditing() }
        if let n = p.picture { try? FileManager.default.removeItem(at: folder.appendingPathComponent(n)) }
        save()
    }

    func clear() { all.forEach(remove) }

    /// Made once each: a row keeps its identity, and a picture is read from disk only once.
    private var items: [UUID: ClipboardHistory.Item] = [:]

    /// Back as something that can be copied.
    func item(_ p: Pin) -> ClipboardHistory.Item {
        if let had = items[p.id] { return had }
        let image = p.picture.flatMap { NSImage(contentsOf: folder.appendingPathComponent($0)) }
        let made = ClipboardHistory.Item(kind: image != nil ? .image : p.paths.isEmpty ? .text : .files, text: p.text, urls: p.paths.map { URL(fileURLWithPath: $0) }, image: image, date: Date())
        items[p.id] = made
        return made
    }
}

/// What a copied bit of text really is, if it's something Brim can help with.
enum SmartText: Equatable {
    case link(URL)
    case email(String)
    case color(NSColor)

    init?(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (3...2000).contains(t.count), !t.contains(where: \.isNewline) else { return nil }
        if let c = Self.color(t) { self = .color(c); return }
        guard t.contains(where: { ".:@".contains($0) }), !t.contains(" "),
              let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let whole = NSRange(t.startIndex..., in: t)
        guard let m = d.firstMatch(in: t, range: whole), m.range == whole, let url = m.url else { return nil }
        if url.scheme == "mailto" { self = .email(t) } else if ["http", "https"].contains(url.scheme) { self = .link(url) } else { return nil }
    }

    /// #F80, #FF8800, #FF8800CC, rgb(255, 136, 0) and rgba(255, 136, 0, 0.8).
    static func color(_ t: String) -> NSColor? {
        if t.hasPrefix("#") {
            var h = String(t.dropFirst())
            guard [3, 6, 8].contains(h.count), h.allSatisfy(\.isHexDigit) else { return nil }
            if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
            if h.count == 6 { h += "FF" }
            guard let v = UInt32(h, radix: 16) else { return nil }
            func part(_ shift: UInt32) -> CGFloat { CGFloat((v >> shift) & 0xFF) / 255 }
            return NSColor(srgbRed: part(24), green: part(16), blue: part(8), alpha: part(0))
        }
        let l = t.lowercased()
        guard l.hasPrefix("rgb"), let a = l.firstIndex(of: "("), l.hasSuffix(")") else { return nil }
        let n = l[l.index(after: a)...].dropLast().split(whereSeparator: { ", /".contains($0) }).compactMap { Double($0) }
        guard (3...4).contains(n.count), n.prefix(3).allSatisfy({ (0...255).contains($0) }) else { return nil }
        return NSColor(srgbRed: n[0] / 255, green: n[1] / 255, blue: n[2] / 255, alpha: n.count > 3 ? min(1, max(0, n[3])) : 1)
    }

    static func hex(_ c: NSColor) -> String {
        let c = c.usingColorSpace(.sRGB) ?? c
        let p = [c.redComponent, c.greenComponent, c.blueComponent] + (c.alphaComponent < 0.999 ? [c.alphaComponent] : [])
        return "#" + p.map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
    }

    static func rgb(_ c: NSColor) -> String {
        let c = c.usingColorSpace(.sRGB) ?? c
        let p = [c.redComponent, c.greenComponent, c.blueComponent].map { "\(Int((min(1, max(0, $0)) * 255).rounded()))" }.joined(separator: ", ")
        return c.alphaComponent < 0.999 ? "rgba(\(p), \(String(format: "%.2g", c.alphaComponent)))" : "rgb(\(p))"
    }

    /// The other way to write a copied colour.
    static func other(_ c: NSColor, than text: String) -> String { text.trimmingCharacters(in: .whitespaces).hasPrefix("#") ? rgb(c) : hex(c) }

    /// The same link without the parts that only tell a website who shared it; nil if there are none.
    static func untracked(_ url: URL) -> URL? {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false), let q = c.percentEncodedQueryItems else { return nil }
        let exact: Set<String> = ["fbclid", "gclid", "dclid", "msclkid", "igshid", "igsh", "mc_cid", "mc_eid", "twclid", "ttclid", "yclid", "_hsenc", "_hsmi", "wt.mc_id", "gbraid", "wbraid"]
        // Elsewhere "si" may mean something.
        let shares = ["youtube.com", "youtu.be", "spotify.com"].contains { url.host == $0 || url.host?.hasSuffix("." + $0) == true }
        let kept = q.filter { !$0.name.lowercased().hasPrefix("utm_") && !exact.contains($0.name.lowercased()) && !(shares && $0.name == "si") }
        guard kept.count < q.count else { return nil }
        c.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return c.url
    }
}
