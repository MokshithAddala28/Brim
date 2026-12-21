import AppKit
import AVFoundation
import PDFKit
import UniformTypeIdentifiers

/// Self-test for the converter and the shelf, with real files.
enum SelfTestConvert {
    private static func check(_ name: String, _ ok: Bool) -> String { (ok ? "PASS " : "FAIL ") + name + "\n" }

    private static func wait(_ seconds: Double, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    }

    /// Every file in `folder` to every format offered for it; each result is opened again.
    static func all(_ folder: String, _ out: URL) -> String {
        var log = ""
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)) ?? []).sorted { $0.path < $1.path }
        for f in files {
            // Each in a folder of its own, so the results are easy to find.
            let dir = out.appendingPathComponent("all/" + f.lastPathComponent)
            try? fm.removeItem(at: dir)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let copy = dir.appendingPathComponent(f.lastPathComponent)
            try? fm.copyItem(at: f, to: copy)
            guard let s = ConvertSession(urls: [copy]) else { log += check("\(f.lastPathComponent) is accepted", false); continue }
            let before = try? Data(contentsOf: copy)
            for t in s.targets {
                var got: Result<URL, Error>?
                let loss = Converter.loss(copy, s.items[0].kind, to: t)
                Converter.convert(copy, to: t) { got = $0 }
                wait(60) { got != nil }
                switch got {
                case .success(let u): log += check("\(f.lastPathComponent) → \(t.rawValue): \(describe(u))\(loss.map { " [\($0)]" } ?? "")", opens(u, t))
                case .failure(let e): log += check("\(f.lastPathComponent) → \(t.rawValue): \(e.localizedDescription)", false)
                case nil: log += check("\(f.lastPathComponent) → \(t.rawValue): too slow", false)
                }
            }
            log += check("\(f.lastPathComponent) itself is untouched", before == (try? Data(contentsOf: copy)))
        }
        return log
    }

    private static func describe(_ u: URL) -> String {
        let size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0
        return "\(u.lastPathComponent) \(size) bytes"
    }

    private static func opens(_ url: URL, _ t: ConvertTarget) -> Bool {
        var u = url, folder: ObjCBool = false
        if FileManager.default.fileExists(atPath: u.path, isDirectory: &folder), folder.boolValue {
            guard let first = try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil).first else { return false }
            u = first
        }
        guard u.pathExtension == t.ext else { return false }
        switch t.group {
        case .picture: return CGImageSourceCreateWithURL(u as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }.map { $0.width > 8 } ?? false
        case .document:
            if t == .pdf { return PDFDocument(url: u).map { $0.pageCount > 0 } ?? false }
            return (try? NSAttributedString(url: u, options: [:], documentAttributes: nil)).map { $0.length > 3 } ?? false
        case .video:
            let a = AVURLAsset(url: u)
            return a.isPlayable && !a.tracks(withMediaType: .video).isEmpty && a.duration.seconds > 0.3
        case .sound:
            guard let f = try? AVAudioFile(forReading: u), f.length > 1000,
                  let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)), (try? f.read(into: b)) != nil else { return false }
            return (0..<Int(b.frameLength)).contains { abs(b.floatChannelData![0][$0]) > 0.1 } // not silent
        }
    }

    /// Drops one of everything on the shelf, the way other apps hand things over.
    static func shelf(_ vm: NotchViewModel, _ out: URL) -> String {
        var log = ""
        let fm = FileManager.default
        vm.shelf.clear()
        let image = NSImage(size: NSSize(width: 60, height: 40), flipped: false) { r in NSColor.systemTeal.setFill(); r.fill(); return true }
        let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        let mine = out.appendingPathComponent("My own file.xyz")
        try? Data([1, 2, 3]).write(to: mine)
        let folder = out.appendingPathComponent("A folder")
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)

        func data(_ d: Data, _ type: String, _ name: String? = nil, plus other: NSItemProvider? = nil) -> NSItemProvider {
            let p = other ?? NSItemProvider()
            p.registerDataRepresentation(forTypeIdentifier: type, visibility: .all) { $0(d, nil); return nil }
            p.suggestedName = name
            return p
        }
        func drop(_ name: String, _ p: [NSItemProvider], _ ok: ([URL]) -> Bool) {
            let had = vm.shelf.urls.count
            _ = vm.handleDrop(p, zone: .shelf)
            wait(3) { vm.shelf.urls.count >= had + p.count }
            let new = Array(vm.shelf.urls.dropFirst(had))
            log += check("\(name): \(new.map(\.lastPathComponent))", ok(new))
        }
        let isMine = { (u: [URL]) in u.count == 1 && Shelf.owns(u[0]) && fm.fileExists(atPath: u[0].path) }
        drop("an unknown file", [NSItemProvider(contentsOf: mine)!]) { $0 == [mine] }
        drop("a folder", [NSItemProvider(contentsOf: folder)!]) { $0.first?.path == folder.path }
        drop("a photo from an app", [data(png, "public.png", "Beach")]) { isMine($0) && $0[0].lastPathComponent == "Beach.png" && (try? Data(contentsOf: $0[0])) == png }
        drop("a picture from a web page is the picture, not its link", [data(png, "public.png", "cat", plus: NSItemProvider(object: URL(string: "https://example.com/cat.png")! as NSURL))]) { isMine($0) && $0[0].pathExtension == "png" }
        drop("a copied picture without a name", [NSItemProvider(object: image)]) { isMine($0) && NSImage(contentsOf: $0[0]) != nil }
        drop("a link", [NSItemProvider(object: URL(string: "https://example.com/a?b=c")! as NSURL)]) { isMine($0) && Shelf.link(in: $0[0])?.absoluteString == "https://example.com/a?b=c" }
        drop("text", [NSItemProvider(object: "Milk / eggs: 2.5 kg\nBread" as NSString)]) { isMine($0) && (try? String(contentsOf: $0[0], encoding: .utf8)) == "Milk / eggs: 2.5 kg\nBread" }
        drop("text with nothing nameable", [NSItemProvider(object: "\n ... \n" as NSString)]) { isMine($0) }
        drop("a very long emoji name", [data(png, "public.png", String(repeating: "👩‍👩‍👧", count: 100))]) { isMine($0) }
        drop("a contact card", [data(Data("BEGIN:VCARD\nVERSION:3.0\nFN:Ann\nEND:VCARD".utf8), "public.vcard", "Ann")]) { isMine($0) }
        drop("data only its app knows", [data(Data([9, 9]), "com.example.thing", "Thing")]) { isMine($0) }
        drop("three at once, in order", [data(png, "public.png", "1"), NSItemProvider(contentsOf: mine)!, data(png, "public.png", "3")]) { $0.count == 2 && $0[1].lastPathComponent == "3.png" }
        let again = Shelf()
        log += check("everything is still there after a restart", again.urls.map(\.path) == vm.shelf.urls.map(\.path))
        let copies = vm.shelf.urls.filter(Shelf.owns)
        if let first = copies.first { vm.shelf.remove(first); log += check("removing one deletes Brim's copy", !fm.fileExists(atPath: first.path)) }
        vm.shelf.clear()
        log += check("clearing deletes all of Brim's copies", !copies.contains { fm.fileExists(atPath: $0.path) })
        log += check("and never the user's own files", fm.fileExists(atPath: mine.path) && fm.fileExists(atPath: folder.path))
        return log
    }
}
