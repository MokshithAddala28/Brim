import AppKit

/// The command bar, sums, notes, pins, clocks and streaks.
enum SelfTestTools {
    static func run(_ parts: [String], vm: NotchViewModel) -> String {
        func check(_ name: String, _ ok: Bool, _ got: Any = "") -> String { "\(ok ? "PASS" : "FAIL") \(name)\(ok ? "" : ": \(got)")\n" }
        let rest = parts.dropFirst().joined(separator: " ")
        func titles() -> [String] { vm.command.results.map(\.title) }

        switch parts.first ?? "" {
        case "open":
            vm.command.apps.sample = ["Safari", "Visual Studio Code", "Calculator", "System Settings", "Café Racer"].map { ($0, URL(fileURLWithPath: "/nowhere/\($0).app")) }
            vm.toggleCommandBar()
        case "key": vm.toggleCommandBar()
        case "type": vm.command.text = rest
        case "down": vm.command.move(1)
        case "enter": vm.runCommand()
        case "first": // first <text>: what's on top
            return check("“\(vm.command.text)” offers \(rest)", titles().first == rest, titles())
        case "shown": // the field is on screen and has the keyboard
            let w = NSApp.windows.first { $0 is NotchPanel }
            func field(_ v: NSView) -> NSTextField? { (v as? NSTextField) ?? v.subviews.lazy.compactMap(field).first }
            let f = w?.contentView.flatMap(field)
            return check("the command bar is on screen and ready to type in", vm.command.isOpen && f?.currentEditor() != nil, "open \(vm.command.isOpen) field \(f != nil) key \(w?.isKeyWindow ?? false)")
        case "closed": return check(rest, !vm.command.isOpen && !vm.isExpanded, "open \(vm.command.isOpen) expanded \(vm.isExpanded)")
        case "tab": return check("on the \(rest) tab", vm.tab.rawValue == rest && !vm.command.isOpen, vm.tab)
        case "pagetimer": vm.timerPage = TimerPage(rawValue: rest) ?? .focus
        case "countdown": vm.countdown.start(Double(parts[1]) ?? 60, name: parts.dropFirst(2).joined(separator: " "))
        case "counting": return check("a timer called \(rest) is counting", vm.countdown.isRunning && vm.countdown.name == rest && vm.activity == .countdown, "\(vm.countdown.name) \(String(describing: vm.activity))")
        case "stopclocks": vm.countdown.cancel(); vm.stopwatch.reset()
        case "stopwatch": vm.stopwatch.toggle()
        case "lap": vm.stopwatch.lap()
        case "copied": return check("the clipboard has \(rest)", vm.clipboard.items.first?.text == rest, vm.clipboard.items.first?.text ?? "nothing")
        case "remember": vm.clipboard.store(text: rest) // onto the clipboard and into the history
        case "samples":
            ["Meeting moved to Thursday at ten", "https://example.com/story?utm_source=news&id=7", "#FF8A3D", "rgb(52, 120, 246)", "sam@example.com"].forEach { vm.clipboard.store(text: $0) }
        case "copypin": if let p = vm.pins.all.first { vm.clipboard.copy(vm.pins.item(p)) }
        case "note": vm.pins.note(rest)
        case "clearpins": vm.pins.clear(); vm.clipboard.clear()
        case "week":
            vm.focusLog.clear()
            for (back, m) in [(0, 50), (1, 75), (2, 25), (3, 100), (4, 50), (6, 25)] { vm.focusLog.add(minutes: m, on: Calendar.current.date(byAdding: .day, value: -back, to: Date())!) }
        case "clearweek": vm.focusLog.clear()
        case "sums":
            let sums: [(String, String)] = [("12*4", "48"), ("(3+4)/2", "3.5"), ("2^10", "1024"), ("15% of 80", "12"), ("80 + 15%", "92"), ("1,200 x 3", "3600"), ("0.1+0.2", "0.3"), ("-3 + 5", "2"), ("10 - 2 - 3", "5")]
            let none = ["42", "hello", "1/0", "2+", "(3", "visual-studio", "2024-", "3 4 +"]
            let us = Locale.current.decimalSeparator == "."
            func to(_ s: String) -> Double { Units.convert(s)?.value ?? .nan }
            func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.01 }
            func time(_ s: String, bare: Bool = false) -> String { Durations.read(s, bareMinutes: bare).map { "\(Int($0.seconds))|\($0.rest)" } ?? "no" }
            let times = [time("tea 4 min"), time("1h30"), time("90s"), time("1:30"), time("10", bare: true), time("10"), time("1.5 hours"), time("laundry 1 hr 5 min"), time("word")]
            var out = sums.map { s, want in check("\(s) = \(want)", !us || Sums.answer(s).map(Sums.plain) == want, Sums.answer(s) as Any) }.joined()
            out += check("a decimal comma works", Sums.answer("1,5*2", decimal: ",") == 3)
            let comma = [Sums.answer("1.5*2", decimal: ","), Sums.answer("1.500*2", decimal: ","), Sums.answer("1.234.567,5+1", decimal: ","), Sums.answer("0.125*8", decimal: ",")]
            out += check("and so does a point there", comma == [3, 3000, 1234568.5, 1], comma)
            let far = Units.convert("1.500 km in m", decimal: ",")?.value ?? .nan
            out += check("also between units", near(far, 1_500_000), far)
            out += check("these aren't sums", none.allSatisfy { Sums.answer($0) == nil }, none.filter { Sums.answer($0) != nil })
            out += check("units", near(to("10 km in miles"), 6.2137) && near(to("72 f to c"), 22.2222) && near(to("5 in cm"), 12.7) && near(to("10 cm in in"), 3.937) && near(to("70 kg"), 154.32) && near(to("60 mph"), 96.56) && near(to("90 min in hours"), 1.5), [to("10 km in miles"), to("72 f to c"), to("5 in cm"), to("10 cm in in"), to("70 kg"), to("60 mph"), to("90 min in hours")])
            out += check("no nonsense between units", Units.convert("5 kg in miles") == nil && Units.convert("4 min") == nil && Units.convert("km") == nil)
            out += check("times", times == ["240|tea", "5400|", "90|", "90|", "600|", "no", "5400|", "3900|laundry", "no"], times)
            return out
        case "smart":
            func kind(_ s: String) -> String {
                switch SmartText(s) { case .link: return "link"; case .email: return "email"; case .color: return "color"; case nil: return "-" }
            }
            let kinds = ["https://example.com/a?b=c", "example.com", "see https://example.com", "sam@example.com", "#f80", "#12345", "rgb(255, 136, 0)", "rgb(300,0,0)", "just words", "3.14"].map(kind)
            let c = SmartText.color("#FF8800")!, clear = SmartText.color("#FF880080")!
            let clean = SmartText.untracked(URL(string: "https://example.com/p?id=7&utm_source=x&fbclid=y")!)?.absoluteString
            var out = check("copied text is recognised", kinds == ["link", "link", "-", "email", "color", "-", "color", "-", "-", "-"], kinds)
            out += check("colours turn into each other", SmartText.rgb(c) == "rgb(255, 136, 0)" && SmartText.hex(SmartText.color("rgb(255, 136, 0)")!) == "#FF8800" && SmartText.hex(clear) == "#FF880080", [SmartText.rgb(c), SmartText.hex(clear)])
            out += check("trackers go, the rest stays", clean == "https://example.com/p?id=7" && SmartText.untracked(URL(string: "https://example.com/p?id=7&si=2")!) == nil && SmartText.untracked(URL(string: "https://youtu.be/abc?si=xyz")!)?.absoluteString == "https://youtu.be/abc", clean ?? "nil")
            return out
        case "pins":
            vm.pins.clear(); vm.clipboard.clear()
            vm.clipboard.store(text: "Keep me"); vm.clipboard.store(text: "Not me")
            vm.pins.toggle(vm.clipboard.items[1])
            vm.pins.note("  Buy milk ")
            let again = Pins()
            var log = check("notes and pins are kept for next time", again.all.map(\.text) == ["Buy milk", "Keep me"] && again.all.map(\.isNote) == [true, false], again.all)
            vm.pins.edit(vm.pins.all[0]); vm.pins.draft = "Buy oat milk"; vm.pins.saveDraft()
            log += check("a note can be changed", vm.pins.all.map(\.text) == ["Buy oat milk", "Keep me"] && vm.pins.draft.isEmpty)
            vm.clipboard.clear()
            log += check("clearing the history keeps them", vm.pins.all.count == 2)
            let red = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { r in NSColor.red.setFill(); r.fill(); return true }
            vm.clipboard.store(image: red); vm.pins.toggle(vm.clipboard.items[0])
            log += check("a picture can be pinned", vm.pins.all[0].picture != nil && Pins().item(vm.pins.all[0]).image != nil)
            let pinned = vm.pins.all[0]
            for _ in 0..<2 { vm.clipboard.copy(vm.pins.item(pinned)) }
            log += check("copying it again doesn't fill the history", vm.clipboard.items.count == 1, vm.clipboard.items.map(\.text))
            vm.clipboard.copy(vm.pins.item(vm.pins.all[2]))
            log += check("a pinned row says it was copied", vm.clipboard.copiedFrom == vm.pins.item(vm.pins.all[2]).id && vm.clipboard.items.first?.text == "Keep me")
            let twice = vm.commands(for: "Keep me").filter { $0.title == "Keep me" }.count
            log += check("and is found once", twice == 1, twice)
            vm.pins.clear(); vm.clipboard.clear()
            return log + check("and removed", Pins().all.isEmpty)
        case "samplepicture": vm.clipboard.store(image: NSImage(size: NSSize(width: 640, height: 400), flipped: false) { r in NSColor.orange.setFill(); r.fill(); return true })
        case "picturetext":
            func wait(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
            func picture(_ words: String) -> NSImage {
                NSImage(size: NSSize(width: 520, height: 120), flipped: false) { r in
                    NSColor.white.setFill(); r.fill()
                    (words as NSString).draw(at: NSPoint(x: 24, y: 36), withAttributes: [.font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black])
                    return true
                }
            }
            vm.clipboard.clear()
            vm.clipboard.store(image: picture("Hello notch 42")); vm.clipboard.copyText(in: vm.clipboard.items[0])
            for _ in 0..<200 where vm.clipboard.reading != nil { wait(0.1) }
            var log = check("the text in a picture", vm.clipboard.items.first?.text.contains("Hello notch") == true, vm.clipboard.items.map(\.text))
            vm.clipboard.store(image: picture("")); vm.clipboard.copyText(in: vm.clipboard.items[0])
            for _ in 0..<200 where vm.clipboard.reading != nil { wait(0.1) }
            log += check("a picture without any says so", vm.clipboard.wordless != nil && vm.clipboard.items[0].kind == .image)
            vm.clipboard.clear()
            return log
        case "zip":
            func wait(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
            let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("brim-zip-\(getpid())")
            defer { try? fm.removeItem(at: dir) }
            for d in ["a", "b", "c/in"] { try? fm.createDirectory(at: dir.appendingPathComponent(d), withIntermediateDirectories: true) }
            let files = ["a/note.txt", "b/note.txt", "c/in/deep.txt"].map { dir.appendingPathComponent($0) }
            for (i, f) in files.enumerated() { try? "file \(i)".write(to: f, atomically: true, encoding: .utf8) }
            vm.shelf.clear()
            [files[0], files[1], dir.appendingPathComponent("c")].forEach { vm.shelf.add($0) }
            vm.shelf.zip()
            for _ in 0..<100 where vm.shelf.isZipping { wait(0.1) }
            let zip = vm.shelf.urls.last, back = dir.appendingPathComponent("back")
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); p.arguments = ["-x", "-k", zip?.path ?? "", back.path]
            try? p.run(); p.waitUntilExit()
            let got = ["note.txt", "note 2.txt", "c/in/deep.txt"].map { (try? String(contentsOf: back.appendingPathComponent($0), encoding: .utf8)) ?? "-" }
            var log = check("a zip joins the shelf", vm.shelf.urls.count == 4 && zip?.lastPathComponent == "3 items.zip" && zip.map(Shelf.owns) == true, vm.shelf.urls)
            log += check("with everything in it", got == ["file 0", "file 1", "file 2"], got)
            log += check("and leaves the originals", files.allSatisfy { fm.fileExists(atPath: $0.path) })
            vm.shelf.clear()
            return log
        case "streak":
            var cal = Calendar(identifier: .gregorian); cal.locale = Locale(identifier: "en_US")
            func day(_ d: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 3, day: d, hour: 12))! } // the 2nd is a Monday
            func n(_ done: [Int], today: Int) -> Int { FocusLog.streak(Dictionary(uniqueKeysWithValues: done.map { (FocusLog.name(day($0), cal), 25) }), to: day(today), cal) }
            var out = check("three days in a row", n([3, 4, 5], today: 5) == 3)
            out += check("today is still open", n([3, 4], today: 5) == 2)
            out += check("a missed weekday ends it", n([2, 3, 5], today: 5) == 1)
            out += check("a weekend off doesn't", n([5, 6, 9], today: 9) == 3 && n([5, 6], today: 9) == 2)
            out += check("nothing is nothing", n([], today: 9) == 0)
            return out
        case "clocks": // really counting
            func wait(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
            let t = Countdown(); var done = ""
            t.finished = { done = $0 }
            // A busy Mac can take longer than it was asked to: go by the time that really passed.
            let from = Date(); t.start(1, name: "Tea"); wait(0.4); t.pause(); let held = t.remaining(), ran = Date().timeIntervalSince(from); wait(0.8)
            var log = check("a paused timer waits", done.isEmpty && t.remaining() == held && abs(held - max(0, 1 - ran)) < 0.05, "\(held) left after \(ran)")
            t.add(1); t.toggle(); wait(1); log += check("a longer one isn't done yet", done.isEmpty && t.isRunning)
            wait(1.2); log += check("and then it's done", done == "Tea" && !t.isActive, done)
            done = ""; t.start(600, name: "Nap"); t.debugSlept(700)
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil); wait(0.5)
            log += check("one that ended while the Mac slept is done at once", done == "Nap", done)
            let s = Stopwatch()
            s.toggle(); wait(0.5); s.lap(); s.toggle(); let at = s.elapsed(); wait(0.4)
            log += check("the stopwatch stops", s.elapsed() == at && abs(at - 0.5) < 0.3 && s.laps.count == 1, at)
            s.toggle(); wait(0.3); log += check("and goes on", s.elapsed() > at + 0.2); s.reset()
            log += check("and starts over", s.elapsed() == 0 && s.laps.isEmpty && !s.isActive)
            return log + check("times read well", Stopwatch.shown(67.46) == "1:07.4" && Stopwatch.shown(3723) == "1:02:03" && Durations.shown(5400) == "1 hr 30 min")
        case "awake":
            let st = Settings.shared
            st.stayAwake(for: 1.2); let on = st.staysAwake
            RunLoop.current.run(until: Date().addingTimeInterval(1.8))
            let off = !st.keepAwake && st.awakeUntil == 0
            st.stayAwake(for: nil); let always = st.staysAwake && st.awakeUntil == 0
            st.letSleep()
            return check("keep awake ends by itself", on && off) + check("or stays on until switched off", always && !st.staysAwake)
        default: return "unknown tool \(parts)\n"
        }
        return ""
    }
}
