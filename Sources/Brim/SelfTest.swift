import AppKit
import EventKit
import SwiftUI

/// Developer self-test: `Brim --selftest <script> <outdir>`.
/// Runs a small script against the real panel, in-process: expand/collapse, switch
/// tabs, send real mouse-down/up events to points in the window, and save PNG
/// snapshots of what the window draws. Never runs in normal use.
///
/// Script lines (coordinates are window points from the top-left):
///   expand | collapse | tab <name> | click <x> <y> | snap <name> | wait <sec> | state | quit
enum SelfTest {
    static var isActive: Bool { CommandLine.arguments.contains("--selftest") }
    /// Set by the window controller: run hover logic at a screen point.
    static var hover: ((NSPoint, Bool) -> Void)?
    /// Screen point at the top centre of the notch.
    static var screenTop: (() -> NSPoint)?
    static var notes: [String] = []
    /// One of the test Macs hangs when asked for an app's icon.
    static var noIcons = false
    static func note(_ s: String) { notes.append(s) }

    static func run(vm: NotchViewModel, panel: NSPanel) {
        vm.openSettings = { SelfTest.note("settings opened") } // never pop a real window in a test
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--selftest"), args.count > i + 2,
              let script = try? String(contentsOfFile: args[i + 1], encoding: .utf8) else { exit(2) }
        let out = URL(fileURLWithPath: args[i + 2])
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var log = "window \(Int(panel.frame.width))x\(Int(panel.frame.height)) at \(panel.frame.origin) level \(panel.level.rawValue)\n"
        let lines = script.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }

        let savedClipboard = NSPasteboard.general.string(forType: .string)
        let usesClipboard = lines.contains { $0.hasPrefix("copytext") }
        func write() {
            if usesClipboard {
                NSPasteboard.general.clearContents()
                if let savedClipboard { NSPasteboard.general.setString(savedClipboard, forType: .string) }
            }
            vm.shelf.clear()
            writeLog()
        }
        func writeLog() { try? log.write(to: out.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8) }

        vm.airDropper = { items in log += "airdrop called with \(items.count) item(s): \(items.map { String(describing: $0) }.joined(separator: ", "))\n" }

        func key(_ chars: String, code: UInt16) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: panel.windowNumber, context: nil, characters: chars,
                                            charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
                    panel.sendEvent(e)
                }
            }
        }

        func step(_ n: Int) {
            guard n < lines.count else { write(); exit(0) }
            let parts = lines[n].split(separator: " ").map(String.init)
            var delay = 0.15
            switch parts[0] {
            case "expand": vm.expand(); delay = 0.8
            case "collapse": vm.collapse(); delay = parts.count > 1 ? Double(parts[1]) ?? 0.8 : 0.8
            case "tab": vm.tab = NotchTab(rawValue: parts[1]) ?? .home; delay = 0.5
            case "wait": delay = Double(parts[1]) ?? 1
            case "state":
                log += "state: expanded=\(vm.isExpanded) tab=\(vm.tab.rawValue) pomodoro=\(vm.pomodoro.phase.rawValue)/\(vm.pomodoro.isRunning ? "running" : "stopped")/\(Int(vm.pomodoro.remaining))s/done\(vm.pomodoro.completedFocus) clip=\(vm.clipboard.items.count) shelf=\(vm.shelf.urls.count) activity=\(String(describing: vm.activity)) dragging=\(vm.isDragging) toast=\(vm.toast ?? "-") ignoresMouse=\(panel.ignoresMouseEvents)\n"
            case "click":
                let x = Double(parts[1]) ?? 0, y = Double(parts[2]) ?? 0
                let h = panel.contentView?.bounds.height ?? panel.frame.height
                let p = NSPoint(x: x, y: h - y)
                let hit = panel.contentView?.hitTest(p)
                log += "click \(Int(x)),\(Int(y)) hit=\(hit.map { String(describing: type(of: $0)) } ?? "nil")\n"
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                        panel.sendEvent(e)
                    }
                }
                delay = 0.5
            case "mousedrag":
                // mousedrag x1 y1 x2 y2: press, slide in steps, release (window points from the top-left).
                let v = parts.dropFirst().compactMap { Double($0) }
                let h = panel.contentView?.bounds.height ?? panel.frame.height
                func send(_ type: NSEvent.EventType, _ x: Double, _ y: Double) {
                    if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: h - y), modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { panel.sendEvent(e) }
                }
                send(.leftMouseDown, v[0], v[1])
                var seen = [vm.tab.rawValue]
                for i in 1...48 {
                    let f = Double(i) / 48
                    send(.leftMouseDragged, v[0] + (v[2] - v[0]) * f, v[1] + (v[3] - v[1]) * f)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.02))
                    if seen.last != vm.tab.rawValue { seen.append(vm.tab.rawValue) }
                }
                log += "drag \(v) tabs: \(seen.joined(separator: " "))\n"
                send(.leftMouseUp, v[2], v[3])
                delay = 0.6
            case "snap":
                if let v = panel.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(parts[1] + ".png"))
                }
            case "backstage": // behind every other window, for when someone is using this Mac
                panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1); panel.orderFrontRegardless()
            case "calm": Motion.stillForTest = true // as with Reduce Motion on
            case "motion": log += SelfTestFilm.check()
            case "digits": log += SelfTestFilm.digits(parts.count > 1, in: panel); delay = 1.2
            case "onstage": // in front again, but out of the pointer's way: macOS only keeps visible layers moving
                panel.ignoresMouseEvents = true; panel.level = .screenSaver; panel.orderFrontRegardless()
                log += "on stage, \(panel.occlusionState.contains(.visible) ? "visible" : "hidden")\n"; delay = 0.3
            case "film": // film <name> <frames> <ms apart> <open|close|tab x|popup …>: what's really on screen while that happens
                delay = SelfTestFilm.run(Array(parts.dropFirst()), vm: vm, panel: panel, out: out)
            case "hover", "drag":
                // dx/dy are offsets in points from the top-centre of the notch (dy downward).
                let o = screenTop?() ?? .zero
                let p = NSPoint(x: o.x + (Double(parts[1]) ?? 0), y: o.y - (Double(parts[2]) ?? 0))
                hover?(p, parts[0] == "drag")
                log += "\(parts[0]) \(parts[1]),\(parts[2]) -> expanded=\(vm.isExpanded) tab=\(vm.tab.rawValue)\n"
                delay = parts.count > 3 ? Double(parts[3]) ?? 0.6 : 0.6
            case "update":
                // update feed <file> | check | install | state
                let u = UpdateChecker.shared
                switch parts[1] {
                case "feed": u.testFeedURL = URL(fileURLWithPath: parts.dropFirst(2).joined(separator: " "))
                case "check": u.check(userInitiated: true); delay = 2
                case "install": u.install(relaunch: false) { ok in SelfTest.note("install finished ok=\(ok)") }; delay = 8
                default: break
                }
                log += "update: current=\(u.currentVersion) state=\(u.state) configured=\(u.isConfigured)\n"
            case "notes": log += "notes: \(SelfTest.notes)\n"; SelfTest.notes = []
            case "checklimit": // the way round GitHub's limit, against the real site
                UpdateChecker.latestFromPage("MokshithAddala28/Brim") { r in
                    guard case .success(let release) = r, let dmg = release.dmg, let sig = release.signature else {
                        DispatchQueue.main.async { log += "FAIL no release found: \(r)\n" }
                        return
                    }
                    for u in [dmg, sig] {
                        var q = URLRequest(url: u); q.httpMethod = "HEAD"
                        URLSession.shared.dataTask(with: q) { _, a, _ in
                            let ok = (a as? HTTPURLResponse)?.statusCode == 200
                            DispatchQueue.main.async { log += (ok ? "PASS" : "FAIL") + " \(release.version): \(u.lastPathComponent) is there\n" }
                        }.resume()
                    }
                }
                delay = 8
            case "copytext":
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(parts.dropFirst().joined(separator: " "), forType: .string)
                delay = 1.2
            case "shelfadd": vm.shelf.add(URL(fileURLWithPath: parts.dropFirst().joined(separator: " ")))
            case "checkaway": // a file on a drive that isn't plugged in, one that was deleted, and one that's there
                let key = "shelf.paths.selftest", here = args[0], gone = "/Volumes/Brim no such drive/a.txt"
                UserDefaults.standard.set([gone, "/tmp/brim-deleted-\(getpid())", here], forKey: key)
                let s = Shelf()
                log += (s.urls.map(\.path) == [URL(fileURLWithPath: here).path] ? "PASS" : "FAIL") + " only files that are there are shown\n"
                s.add(URL(fileURLWithPath: "/usr"))
                let kept = UserDefaults.standard.stringArray(forKey: key) ?? []
                log += (kept.contains(gone) && kept.count == 3 ? "PASS" : "FAIL") + " a file on an unplugged drive is remembered, a deleted one isn't\n"
                s.clear()
                log += (UserDefaults.standard.stringArray(forKey: key) == [] ? "PASS" : "FAIL") + " clearing the shelf forgets it too\n"
            case "pasteboard":
                let files = (NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.map(\.lastPathComponent) ?? []
                log += "pasteboard: text=\(NSPasteboard.general.string(forType: .string) ?? "nil") files=\(files)\n"
            case "fakecal": vm.calendar.loadSample()
            case "fakemusic": vm.nowPlaying.debugSample()
            case "checkbusyapp": // checkbusyapp <app>: an app that has stopped answering
                let from = Date()
                NSAppleScript(source: Script.limited("tell application \"\(parts[1])\" to return name of window 1"))?.executeAndReturnError(nil)
                let took = Date().timeIntervalSince(from)
                log += (took < 6 ? "PASS" : "FAIL") + " a stuck app holds Brim up for \(String(format: "%.1f", took)) s\n"
            case "checkscript":
                let answer = NSAppleScript(source: Script.limited("tell me\nif 1 is 2 then return {\"\"}\nreturn {\"a\", 7}\nend tell"))?.executeAndReturnError(nil)
                log += (answer?.atIndex(2)?.int32Value == 7 ? "PASS" : "FAIL") + " scripts still give their answer\n"
            case "petmood": vm.petTestMood = parts.count > 1 ? PetMood(rawValue: parts[1]) : nil; log += "pet: \(vm.petMood()?.rawValue ?? "hidden")\n"
            case "petframes": // petframes <mood> <count>: frames at 30 fps, 12x size, for a preview GIF
                let mood = PetMood(rawValue: parts[1]) ?? .music
                let pet = PetView(frame: CGRect(x: 0, y: 0, width: 60 * 6, height: 34 * 6))
                pet.mood = mood
                for i in 0..<(Int(parts[2]) ?? 30) {
                    pet.pose(at: 1000 + Double(i) / 30)
                    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 720, pixelsHigh: 408, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                     isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                          let c = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { break }
                    c.setFillColor(.black); c.fill(CGRect(x: 0, y: 0, width: 720, height: 408))
                    c.translateBy(x: 0, y: 408); c.scaleBy(x: 2, y: -2) // layers count from the top here
                    pet.layer?.render(in: c)
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: out.appendingPathComponent(String(format: "pet-%@-%03d.png", mood.rawValue, i)))
                }
            case "dragstate": vm.isDragging = parts[1] == "on"; delay = 0.5
            case "zone": vm.hoveredZone = DropZone(rawValue: parts[1]); delay = 0.5
            case "dropfile", "droptext":
                let zone = DropZone(rawValue: parts[1]) ?? .shelf
                let rest = parts.dropFirst(2).joined(separator: " ")
                let provider = parts[0] == "dropfile" ? NSItemProvider(contentsOf: URL(fileURLWithPath: rest))! : NSItemProvider(object: rest as NSString)
                vm.isDragging = true
                let ok = vm.handleDrop([provider], zone: zone)
                log += "\(parts[0]) to \(zone.rawValue) accepted=\(ok)\n"
                delay = 0.8
            case "type": parts.dropFirst().joined(separator: " ").forEach { key(String($0), code: 0) }; delay = 0.4
            case "return": key("\r", code: 36); delay = 0.5
            case "keywindow":
                log += "key=\(panel.isKeyWindow) firstResponder=\(panel.firstResponder.map { String(describing: type(of: $0)) } ?? "nil")\n"
            case "checknextfull":
                for (h, m, want) in [(14, 20, 15), (14, 59, 15), (9, 0, 10), (0, 1, 1), (22, 30, 23)] {
                    let t = Calendar.current.date(bySettingHour: h, minute: m, second: 7, of: Date())!
                    let got = Calendar.current.dateComponents([.hour, .minute], from: CalendarStore.nextFullHour(after: t))
                    log += (got.hour == want && got.minute == 0 ? "PASS" : "FAIL") + " a new event at \(h):\(m) starts at \(got.hour!):\(got.minute!)\n"
                }
            case "reminders": log += "reminders: \(vm.calendar.reminders.map(\.title)) draft='\(vm.calendar.draft)' due=\(vm.calendar.draftDue.rawValue)\n"
            case "dropfiles": // dropfiles <zone> <path>|<path>…
                let urls = parts.dropFirst(2).joined(separator: " ").split(separator: "|").map { URL(fileURLWithPath: String($0)) }
                _ = vm.handleDrop(urls.map { NSItemProvider(contentsOf: $0)! }, zone: DropZone(rawValue: parts[1]) ?? .convert)
                delay = 0.8
            case "checkbusy": // checkbusy <name>: is that file's conversion still the one shown?
                log += (vm.convert?.files.first?.lastPathComponent == parts[1] ? "PASS" : "FAIL") + " \(parts.dropFirst(2).joined(separator: " ")): \(vm.convert?.files.first?.lastPathComponent ?? "none")\n"
            case "maketext": try? String(repeating: "Brim ", count: 200).write(to: out.appendingPathComponent(parts[1]), atomically: true, encoding: .utf8)
            case "dropmade": _ = vm.handleDrop([NSItemProvider(contentsOf: out.appendingPathComponent(parts[1]))!], zone: .convert); delay = 0.4
            case "choose": parts[1].split(separator: ",").compactMap { ConvertTarget(rawValue: String($0)) }.forEach { vm.convert?.toggle($0) }
            case "convert": // convert [seconds]: press Convert
                vm.convert?.start()
                delay = parts.count > 1 ? Double(parts[1]) ?? 1 : 1
            case "proceed": vm.convert?.proceed(); delay = parts.count > 1 ? Double(parts[1]) ?? 3 : 3
            case "cancel": vm.convert?.reset()
            case "selfinstall": // selfinstall <app> <folder>: the copying part, into a test folder
                let to = URL(fileURLWithPath: parts[2]).appendingPathComponent("Brim.app")
                do { try SelfInstaller.install(URL(fileURLWithPath: parts[1]), to: to); log += "selfinstall ok\n" } catch { log += "selfinstall failed\n" }
                let places = ["/Volumes/Brim 1/Brim.app", "/private/var/folders/x/AppTranslocation/A/d/Brim.app", NSHomeDirectory() + "/Downloads/Brim.app", "/Applications/Brim.app", NSHomeDirectory() + "/Applications/Brim.app", NSHomeDirectory() + "/Code/Brim.app"]
                log += "temporary: \(places.map { SelfInstaller.isTemporary(URL(fileURLWithPath: $0)) })\n"
            case "checkoffice": // a Word document made here, to PDF
                let from = out.appendingPathComponent("letter.docx")
                let text = NSAttributedString(string: String(repeating: "Hello from Brim. ", count: 900), attributes: [.font: NSFont.systemFont(ofSize: 14)])
                _ = try? Converter.textDocument(text, to: from, .docx)
                Converter.convert(from, to: .pdf) { r in
                    let pages = (try? r.get()).flatMap { CGPDFDocument($0 as CFURL) }?.numberOfPages ?? 0
                    log += (pages > 1 ? "PASS" : "FAIL") + " a Word document becomes a PDF of \(pages) pages\n"
                }
                delay = 12
            case "convertall", "shelfkinds", "pomotest":
                // From a timer: inside a main-queue block, the main queue can't deliver the results waited for.
                Timer.scheduledTimer(withTimeInterval: 0.01, repeats: false) { _ in
                    log += parts[0] == "pomotest" ? SelfTestPomodoro.run() : parts[0] == "shelfkinds" ? SelfTestConvert.shelf(vm, out) : SelfTestConvert.all(parts[1], out)
                    step(n + 1)
                }
                return
            case "checkanimation": // a moving PNG, and a TIFF with pages, to GIF
                for (name, type) in [("moving.png", "public.png"), ("pages.tiff", "public.tiff")] {
                    let from = out.appendingPathComponent(name), to = out.appendingPathComponent(name + ".gif")
                    let d = CGImageDestinationCreateWithURL(from as CFURL, type as CFString, 3, nil)!
                    for c in [CGColor(red: 1, green: 0, blue: 0, alpha: 1), CGColor(red: 0, green: 1, blue: 0, alpha: 1), CGColor(red: 0, green: 0, blue: 1, alpha: 1)] {
                        let g = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                        g.setFillColor(c); g.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
                        CGImageDestinationAddImage(d, g.makeImage()!, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.3]] as CFDictionary)
                    }
                    CGImageDestinationFinalize(d)
                    let moving = type == "public.png"
                    _ = try? Converter.image(from, to: to, .gif)
                    let src = CGImageSourceCreateWithURL(to as CFURL, nil), n = src.map(CGImageSourceGetCount) ?? 0
                    let gif = src.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                    let shown = gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0
                    log += (n == (moving ? 3 : 1) ? "PASS" : "FAIL") + " \(name) as a GIF has \(n) frame(s)\n"
                    if moving { log += (abs(shown - 0.3) < 0.02 ? "PASS" : "FAIL") + " each frame stays as long as before: \(shown)\n" }
                    let says = Converter.loss(from, .image, to: .gif) ?? ""
                    log += (says.contains("first frame") != moving ? "PASS" : "FAIL") + " \(name) warns: \(says)\n"
                }
            case "convertstate":
                log += "convert: \(vm.convert.map { "files=\($0.files.map(\.lastPathComponent)) targets=\($0.targets.map(\.rawValue)) chosen=\($0.chosen.map(\.rawValue).sorted()) state=\($0.state)" } ?? "none")\n"
            case "checkkeep":
                Settings.shared.clipboardLimit = 40
                let pb = NSPasteboard(name: .init("brim-selftest-keep-\(getpid())"))
                for i in 1...30 { pb.clearContents(); pb.setString("Text \(i)", forType: .string); vm.clipboard.read(pb) }
                pb.releaseGlobally()
                let had = vm.clipboard.items.count
                Settings.shared.clipboardLimit = 20
                log += (had == 30 && vm.clipboard.items.count == 20 && vm.clipboard.items.first?.text == "Text 30" ? "PASS" : "FAIL") + " choosing 20 leaves the newest 20 of \(had): \(vm.clipboard.items.count)\n"
            case "battery":
                vm.battery.debugSet(plugged: parts[1] != "off", charging: parts[1] == "charging", percent: parts.count > 2 ? Int(parts[2]) : nil); delay = 0.5
            case "popup": log += SelfTestPopups.run(Array(parts.dropFirst()), vm: vm); delay = 0.5
            case "checkpictures": // two different pictures of one size, then the first again
                let pb = NSPasteboard(name: .init("brim-selftest-\(getpid())"))
                for c in [NSColor.systemRed, .systemBlue, .systemRed] {
                    let i = NSImage(size: NSSize(width: 60, height: 40), flipped: false) { r in c.setFill(); r.fill(); return true }
                    pb.clearContents()
                    pb.setData(NSBitmapImageRep(data: i.tiffRepresentation!)!.representation(using: .png, properties: [:])!, forType: .png)
                    vm.clipboard.read(pb)
                }
                pb.releaseGlobally()
                let n = vm.clipboard.items.filter { $0.kind == .image }.count
                log += (n == 2 ? "PASS" : "FAIL") + " two pictures of the same size are both kept, a repeat only once: \(n)\n"
            case "clipitems": log += "clipboard items: \(vm.clipboard.items.map { "\($0.kind):\($0.text)" })\n"
            case "haptics": log += "haptics fired: \(Haptic.fired)\n"; Haptic.fired = []
            case "pomo":
                switch parts[1] {
                case "start": vm.pomodoro.start()
                case "pause": vm.pomodoro.pause()
                case "skip": vm.pomodoro.skip()
                case "reset": vm.pomodoro.reset()
                case "fast": vm.pomodoro.debugSetRemaining(Double(parts[2]) ?? 1)
                default: break
                }
                delay = 0.4
            case "set":
                let st = Settings.shared, v = parts.count > 2 ? parts[2] : ""
                switch parts[1] {
                case "haptic": st.hapticStrength = Settings.HapticStrength(rawValue: v.capitalized) ?? .medium
                case "opendelay": st.openDelay = Settings.OpenDelay(rawValue: v.capitalized) ?? .instant
                case "starttab": st.startTab = v == "home" ? .home : .last
                case "pet": st.showPet = v == "on"
                case "compactcard": st.compactCard = v == "camera" ? .camera : .timer
                case "lyrics": st.lyrics = Settings.LyricsChoice(rawValue: v) ?? .ask
                case "lyricsclosed": st.lyricsWhenClosed = v == "on"
                case "popups": st.popupBattery = v == "on"; st.popupHeadphones = v == "on"
                case "levels": st.showLevels = v == "on"
                case "events": st.activityEvents = v == "on"
                case "calendar": st.showCalendar = v == "on"
                case "ai": st.showAI = v == "on"
                case "music": st.activityMusic = v == "on"
                case "pomoactivity": st.activityPomodoro = v == "on"
                case "focus": st.focusMinutes = Int(v) ?? 25
                case "sessions": st.sessionsBeforeLongBreak = Int(v) ?? 4
                case "autostart": st.autoStartNext = v == "on"
                case "sound": st.pomodoroSound = v == "on"
                case "pomohaptic": st.hapticOnPomodoro = v == "on"
                case "scrollhaptic": st.hapticOnScroll = v == "on"
                case "size": st.panelSize = v == "small" ? .small : .medium
                case "systemtab": st.showSystem = v == "on"
                case "keepawake": st.keepAwake = v == "on"
                case "keepawakeswitch": st.showKeepAwake = v == "on"
                case "style": st.islandStyle = Settings.IslandStyle.allCases.first { "\($0)" == v } ?? .halfPill
                case "timertab": st.showTimer = v == "on"
                case "soundtab": st.showSound = v == "on"
                case "drivestab": st.showDrives = v == "on"
                case "clipboardtab": st.showClipboard = v == "on"
                case "shelftab": st.showShelf = v == "on"
                case "appvolumes": st.appVolumes = v == "on"
                case "reset": st.resetToDefaults()
                default: log += "unknown setting \(parts[1])\n"
                }
                delay = 0.4
            case "camera":
                if parts.count > 1 {
                    let map: [String: CameraPreview.Access] = ["granted": .granted, "denied": .denied, "unknown": .unknown, "none": .noCamera]
                    vm.camera.debugSetAccess(map[parts[1]] ?? .unknown)
                }
                log += "camera: access=\(vm.camera.access) wantsOn=\(vm.camera.wantsOn) visible=\(vm.camera.isVisible) running=\(vm.camera.isRunning) wouldRun=\(vm.camera.wouldRun)\n"
            case "swipe":
                // swipe <dx> [dy] [strip|off]: a two-finger swipe over the week strip (or away from it)
                let dx = Double(parts[1]) ?? 0, dy = parts.count > 2 ? Double(parts[2]) ?? 0 : 0
                let f = vm.calendar.stripFrame
                let p = (parts.count > 3 && parts[3] == "off") ? CGPoint(x: f.midX, y: f.maxY + 80) : CGPoint(x: f.midX, y: f.midY)
                var used = vm.handleScroll(at: p, deltaX: 0, deltaY: 0, began: true, ended: false, momentum: false)
                for _ in 0..<6 { used = vm.handleScroll(at: p, deltaX: dx / 6, deltaY: dy / 6, began: false, ended: false, momentum: false) || used }
                _ = vm.handleScroll(at: p, deltaX: dx / 2, deltaY: 0, began: false, ended: false, momentum: true)
                _ = vm.handleScroll(at: p, deltaX: 0, deltaY: 0, began: false, ended: true, momentum: false)
                log += "swipe \(Int(dx)),\(Int(dy)) at \(Int(p.x)),\(Int(p.y)) used=\(used) week=\(vm.calendar.weekStart.formatted(.dateTime.month(.abbreviated).day()))\n"
                delay = 0.5
            case "fingers":
                // fingers down | move <dx> [dy] | up | momentum <dx>: one step of a trackpad swipe over the strip
                let f = vm.calendar.stripFrame, p = CGPoint(x: f.midX, y: f.midY)
                var used = false
                switch parts[1] {
                case "down": used = vm.handleScroll(at: p, deltaX: 0, deltaY: 0, began: true, ended: false, momentum: false)
                case "move":
                    let dx = Double(parts[2]) ?? 0, dy = parts.count > 3 ? Double(parts[3]) ?? 0 : 0
                    for _ in 0..<4 { used = vm.handleScroll(at: p, deltaX: dx / 4, deltaY: dy / 4, began: false, ended: false, momentum: false) || used }
                case "momentum": used = vm.handleScroll(at: p, deltaX: Double(parts[2]) ?? 0, deltaY: 0, began: false, ended: false, momentum: true)
                case "flick":
                    // Fingers lift, then the coast arrives right away in small steps, like a real trackpad.
                    _ = vm.handleScroll(at: p, deltaX: 0, deltaY: 0, began: false, ended: true, momentum: false)
                    let total = Double(parts[2]) ?? 0
                    for i in 0..<10 {
                        let step = total * Double(10 - i) / 55   // slowing down
                        used = vm.handleScroll(at: p, deltaX: step, deltaY: 0, began: false, ended: false, momentum: true) || used
                        RunLoop.current.run(until: Date().addingTimeInterval(0.016))
                    }
                default: used = vm.handleScroll(at: p, deltaX: 0, deltaY: 0, began: false, ended: true, momentum: false)
                }
                log += "fingers \(parts.dropFirst().joined(separator: " ")) used=\(used) offset=\(Int(vm.calendar.pageOffset))\n"
                delay = 0.15
            case "week":
                log += "week=\(vm.calendar.weekStart.formatted(.dateTime.month(.abbreviated).day())) offset=\(Int(vm.calendar.pageOffset)) selected=\(vm.calendar.selectedDay.formatted(.dateTime.month(.abbreviated).day())) haptics=\(Haptic.fired)\n"
                Haptic.fired = []
            case "daybefore": vm.calendar.shiftDays(-1) // as if the date changed while the notch was closed
            case "checktoday": log += (Calendar.current.isDateInToday(vm.calendar.selectedDay) == (parts[1] == "yes") ? "PASS" : "FAIL") + " \(parts.dropFirst(2).joined(separator: " "))\n"
            case "realswipe":
                // A real NSEvent scroll through the panel's hosting view (tests the coordinate plumbing).
                let f = vm.calendar.stripFrame
                let h = panel.contentView?.bounds.height ?? 0
                let screenPt = panel.convertPoint(toScreen: NSPoint(x: f.midX, y: h - f.midY))
                let primaryH = NSScreen.screens.first?.frame.height ?? 0
                let dx = Int32(Double(parts[1]) ?? 0)
                for (i, phase) in [(0, 1), (1, 2), (2, 2), (3, 4)] { // began, changed, changed, ended
                    guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0,
                                           wheel2: i == 0 || i == 3 ? 0 : dx / 2, wheel3: 0) else { continue }
                    cg.location = CGPoint(x: screenPt.x, y: primaryH - screenPt.y)
                    cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase))
                    cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                    cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(panel.windowNumber))
                    cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(panel.windowNumber))
                    if let e = NSEvent(cgEvent: cg) { panel.sendEvent(e) }
                }
                log += "realswipe \(dx) -> week=\(vm.calendar.weekStart.formatted(.dateTime.month(.abbreviated).day()))\n"
                delay = 0.5
            case "events":
                log += "events on \(vm.calendar.selectedDay.formatted(.dateTime.month(.abbreviated).day())): \(vm.calendar.eventsForSelectedDay.map { "\($0.title)@\($0.isAllDay ? "allday" : $0.start.formatted(.dateTime.hour().minute()))-\($0.end.formatted(.dateTime.hour().minute()))" }) adding=\(vm.calendar.isAddingEvent) start=\(vm.calendar.eventStart.formatted(.dateTime.hour().minute())) len=\(vm.calendar.eventLength.rawValue)\n"
            case "checkauto": // checkauto off | on: does the timer still look for updates?
                let u = UpdateChecker.shared, was = u.lastChecked
                u.testFeedURL = URL(fileURLWithPath: "/dev/null")
                Settings.shared.autoCheckUpdates = parts[1] == "on"
                u.automaticCheck()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    log += ((u.lastChecked != was) == (parts[1] == "on") ? "PASS" : "FAIL") + " switched \(parts[1]): \(u.lastChecked == was ? "didn't look" : "looked") for updates\n"
                }
                delay = 1
            case "tabs": log += "visible tabs: \(vm.visibleTabs.map(\.rawValue))\n"
            case "size":
                log += "size: setting=\(vm.panelSize.rawValue) open=\(Int(vm.expandedSize.width))x\(Int(vm.expandedSize.height)) window=\(Int(panel.frame.width))x\(Int(panel.frame.height)) titles=\(vm.showsTabTitles) tabs=\(vm.visibleTabs.count)\n"
            case "checkoverdue":
                let day = Calendar.current.startOfDay(for: Date()), noon = day.addingTimeInterval(12 * 3600)
                for (due, allDay, want, name) in [(day, true, false, "due today, no time"), (day.addingTimeInterval(-86400), true, true, "due yesterday, no time"),
                                                  (day.addingTimeInterval(9 * 3600), false, true, "due at 9 this morning"), (day.addingTimeInterval(18 * 3600), false, false, "due at 6 tonight")] {
                    let r = CalendarStore.Reminder(id: name, title: name, due: due, isAllDay: allDay, color: .orange)
                    log += (r.isOverdue(at: noon) == want ? "PASS" : "FAIL") + " at noon, \(name): \(r.isOverdue(at: noon) ? "late" : "not late")\n"
                }
            case "system":
                vm.system.sample()
                log += "system: cpu=\(String(format: "%.2f", vm.system.cpu)) gpu=\(vm.system.gpu.map { String(format: "%.2f", $0) } ?? "nil") mem=\(SystemMonitor.bytes(vm.system.memoryUsed))/\(SystemMonitor.bytes(vm.system.memoryTotal)) history=\(vm.system.cpuHistory.count) active=\(vm.system.isActive)\n"
            case "checkfinish": // a reminder in no list can't be saved, and touches nothing of the user's
                let store = EKEventStore(), r = EKReminder(eventStore: store)
                r.title = "Brim test"
                let why = CalendarStore.finish(r, in: store)
                log += (why != nil && !r.isCompleted ? "PASS" : "FAIL") + " a reminder that can't be saved stays, and says why: \(why ?? "nothing")\n"
            case "audio":
                let a = vm.audio
                log += "audio: out=\(a.output.current?.name ?? "nil") vol=\(a.output.volume.map { String(format: "%.2f", $0) } ?? "nil") muted=\(a.output.muted) outs=\(a.output.devices.map(\.name)) in=\(a.input.current?.name ?? "nil") invol=\(a.input.volume.map { String(format: "%.2f", $0) } ?? "nil") canMuteIn=\(a.input.canMute) apps=\(vm.appVolumes.apps.map(\.name)) access=\(vm.appVolumes.access) appsVisible=\(vm.appVolumes.isVisible)\n"
            case "checkmic":
                let off = AudioDevices.pressMute(level: 0.4, saved: nil), on = AudioDevices.pressMute(level: off.level, saved: off.saved)
                log += (off.level == 0 && on.level == 0.4 && on.saved == nil ? "PASS" : "FAIL") + " muting and unmuting gives the same level back: \(on.level)\n"
                let after = AudioDevices.pressMute(level: 0, saved: nil).level
                log += (after > 0.1 ? "PASS" : "FAIL") + " a microphone muted before Brim restarted comes back on: \(after)\n"
            case "drives":
                log += "drives: \(vm.drives.drives.map { "\($0.name) [\($0.detail)] image=\($0.isDiskImage)" }) problem=\(vm.drives.problem ?? "-")\n"
            case "eject":
                if let d = vm.drives.drives.first(where: { $0.name == parts.dropFirst().joined(separator: " ") }) { vm.drives.eject(d) } else { log += "eject: no such drive\n" }
                delay = 3
            case "settingswindow":
                // settingswindow <page> [height]. Rendered off-screen so it never takes focus.
                let page = SettingsPage(rawValue: parts.count > 1 ? parts[1] : "general") ?? .general
                let host = NSHostingView(rootView: SettingsView(startPage: page))
                let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 720, height: parts.count > 2 ? Double(parts[2]) ?? 560 : 560), styleMask: [.borderless], backing: .buffered, defer: false)
                w.contentView = host
                w.orderBack(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("settings-\(page.rawValue).png"))
                    }
                    w.orderOut(nil)
                }
                delay = 1.2
            case "setup": // setup open <item,item…> | state <item> <state> | click <x> <y> | snap <name> | new | real
                log += SelfTestSetup.run(Array(parts.dropFirst()), vm: vm, out: out); delay = 0.5
            case "music": log += SelfTestMusic.run(Array(parts.dropFirst()), vm: vm); delay = 0.6
            case "noicons": SelfTest.noIcons = true
            case "tool", "cal": // from a timer, like pomotest: some of these wait for real time to pass
                Timer.scheduledTimer(withTimeInterval: 0.01, repeats: false) { _ in
                    log += parts[0] == "cal" ? SelfTestCalendar.run(Array(parts.dropFirst()), vm: vm) : SelfTestTools.run(Array(parts.dropFirst()), vm: vm)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { step(n + 1) }
                }
                return
            case "face": log += SelfTestFace.run(parts, out: out)
            case "nonotch": // act as if this Mac had no notch
                NotchGeometry.testWithoutNotch = true
                NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
                delay = 0.5
            case "screens":
                log += "screens: \(NSScreen.screens.map(\.frame)) keyboard on \(NSScreen.main?.frame ?? .zero)\n"
                let want = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
                log += (want.map { $0.frame.contains(CGPoint(x: panel.frame.midX, y: panel.frame.maxY - 1)) } == true ? "PASS" : "FAIL") + " the island is on the notch's screen, or the main one\n"
            case "sizes": log += "sizes: \(vm.style.rawValue) closed=\(vm.collapsedSize) open=\(vm.expandedSize) gap=\(vm.topGap) expanded=\(vm.isExpanded)\n"
            case "awake": // what macOS itself says this Brim is holding
                let p = Process(), pipe = Pipe()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["-g", "assertions"]; p.standardOutput = pipe
                try? p.run()
                let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                let mine = text.split(separator: "\n").filter { $0.contains("pid \(getpid())(") }
                log += "awake: mac=\(mine.contains { $0.contains("PreventUserIdleSystemSleep") }) screen=\(mine.contains { $0.contains("DisplaySleep") }) switch=\(Settings.shared.keepAwake)\n"
            case "render": log += SelfTestMixer.renderTest()
            case "mixer":
                SelfTestMixer.run(parts) { log += $0; writeLog() }
                delay = parts.count > 2 ? Double(parts[2]) ?? 150 : 150
            case "quit": write(); exit(0)
            default: log += "unknown: \(lines[n])\n"
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { step(n + 1) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { step(0) }
    }
}
