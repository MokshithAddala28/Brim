import AppKit

/// The closed notch's pop-ups, fed with made-up changes: the Mac's own volume and brightness are never touched.
enum SelfTestPopups {
    static func run(_ parts: [String], vm: NotchViewModel) -> String {
        func check(_ name: String, _ ok: Bool, _ got: Any = "") -> String { "\(ok ? "PASS" : "FAIL") \(name)\(ok ? "" : ": \(got)")\n" }
        let speakers = AudioDevice(id: 1, name: "MacBook Speakers", uid: "a", symbol: "speaker.wave.2")
        let pods = AudioDevice(id: 2, name: "Sample Buds", uid: "b", symbol: "airpodspro")
        func side(_ d: AudioDevice, _ v: Float?, muted: Bool = false) -> AudioDevices.Side { .init(devices: [speakers, pods], current: d, volume: v, muted: muted, canMute: true) }

        switch parts.first ?? "" {
        case "volume": // popup volume <level> [muted|headphones]: as if Brim had answered the key
            LevelKeys.shared.show(Popups.volume(Double(parts[1]) ?? 0.5, muted: parts.last == "muted", on: parts.last == "headphones" ? pods : speakers), false)
        case "brightness": LevelKeys.shared.show(Popups.brightness(Double(parts[1]) ?? 0.5), false)
        case "outside": vm.soundChanged(from: side(speakers, 0.4), to: side(speakers, 0.6)) // changed, but not with a key
        case "keys": return keys(speakers, pods, vm.popups, check)
        case "realkeys": return realKeys(check)
        case "headphones": vm.soundChanged(from: side(speakers, 0.5), to: side(pods, 0.4))
        case "headphonesbattery": vm.popups.show(Popups.headphones(pods, battery: Int(parts[1])), for: 3)
        case "is":
            let now = vm.popup.map { "\($0.kind)" } ?? "none"
            return check("\(parts.dropFirst(2).joined(separator: " ")): \(now)", now == parts[1], "expected \(parts[1])")
        case "rules":
            typealias B = Popups.Battery
            func battery(_ a: Int?, _ b: Int?, plugged p: Bool = false, was: Bool? = nil) -> Popups.Kind? {
                Popups.battery(from: B(percent: a, plugged: was ?? p), to: B(percent: b, plugged: p))?.kind
            }
            var steps: [Int] = []
            for p in stride(from: 30, to: 5, by: -1) where battery(p, p - 1) != nil { steps.append(p - 1) }
            var log = check("low battery is said twice, at 20 and 10", steps == [20, 10], steps)
            log += check("not while charging, nor at launch", battery(21, 20, plugged: true) == nil && battery(nil, 9) == nil)
            log += check("full is said once, when it gets there", battery(99, 100, plugged: true) == .charged && battery(100, 100, plugged: true) == nil && battery(100, 100, plugged: true, was: false) == nil)
            log += check("the same volume twice says nothing", Popups.sound(from: side(speakers, 0.5), to: side(speakers, 0.5)) == nil)
            log += check("a switch to speakers says nothing", Popups.sound(from: side(pods, 0.5), to: side(speakers, 0.9)) == nil)
            let json = #"{"SPBluetoothDataType":[{"controller_properties":{},"device_connected":[{"A Mouse":{"device_batteryLevelMain":"50%"}},{"Sample Buds":{"device_batteryLevelCase":"10%","device_batteryLevelLeft":"82%","device_batteryLevelRight":"79%","device_minorType":"Headphones"}},{"Old Headset":{"device_minorType":"Headphones"}}],"device_not_connected":[{"Other Buds":{"device_batteryLevelLeft":"5%"}}]}]}"#
            func level(_ n: String) -> Int? { HeadphoneBattery.level(of: n, in: Data(json.utf8)) }
            log += check("headphone battery is the emptier side, without the case", level("Sample Buds") == 79 && level("A Mouse") == 50 && level("Old Headset") == nil && level("Other Buds") == nil)
            return log
        default: return "unknown popup \(parts)\n"
        }
        return ""
    }

    /// Every key on a pretend Mac: what it does, what it shows, and what's left to macOS.
    private static func keys(_ speakers: AudioDevice, _ pods: AudioDevice, _ popups: Popups, _ check: (String, Bool, Any) -> String) -> String {
        let k = LevelKeys.shared, was = (k.mac, k.show)
        defer { (k.mac, k.show) = was }
        var out = AudioDevices.Side(current: speakers, volume: 0.5, muted: false, canMute: true)
        var screen: Double? = 0.5, locked = false, works = true, shown: [(p: Popups.Popup, atEnd: Bool)] = []
        k.show = { shown.append(($0, $1)) }
        k.mac = .init(isLocked: { locked }, output: { out }, setVolume: { out.volume = Float($0); if $0 > 0 { out.muted = false } }, toggleMute: { out.muted.toggle() },
                      brightness: { screen }, setBrightness: { if works { screen = $0 }; return works }, click: { _ in })
        func press(_ key: LevelKeys.Key, _ flags: NSEvent.ModifierFlags = [], again: Bool = false) -> Bool {
            let down = k.answer(.init(key: key, isDown: true, isRepeat: again), flags)
            return down == k.answer(.init(key: key, isDown: false, isRepeat: false), flags) && down // letting go goes the same way
        }
        var log = check("reads a key going down, held and up", LevelKeys.read(0x000A00) == .init(key: .volumeUp, isDown: true, isRepeat: false)
            && LevelKeys.read(0x020A01) == .init(key: .brightnessUp, isDown: true, isRepeat: true) && LevelKeys.read(0x070B00) == .init(key: .mute, isDown: false, isRepeat: false), "")
        log += check("play, caps lock and other keys aren't Brim's", [16, 17, 18, 19, 20, 4, 21, 22].allSatisfy { LevelKeys.read($0 << 16 | 0xA00) == nil }, "")
        log += check("volume up", press(.volumeUp) && out.volume == 0.5625 && shown.last?.p.text == "56%", shown)
        for _ in 0..<12 { _ = press(.volumeUp, again: true) }
        log += check("full, and that's the end", out.volume == 1 && shown.last?.atEnd == true && shown.first?.atEnd == false, out)
        for _ in 0..<20 { _ = press(.volumeDown, again: true) }
        log += check("down to nothing", out.volume == 0 && shown.last?.p.text == "Muted", out)
        log += check("quarter steps with Shift and Option", press(.volumeUp, [.shift, .option]) && out.volume == 1 / 64.0, out)
        log += check("mute, and a held key doesn't flicker", press(.mute) && out.muted && press(.mute, again: true) && out.muted && shown.last?.p.text == "Muted", out)
        log += check("turning it up unmutes", press(.volumeUp) && !out.muted, out)
        log += check("brightness", press(.brightnessDown) && screen == 0.4375 && shown.last?.p.kind == .brightness, screen ?? -1)
        log += check("headphones show themselves", Popups.volume(0.5, muted: false, on: pods).symbol == "airpodspro" && Popups.volume(0.5, muted: false, on: speakers).symbol == "speaker.wave.3.fill", "")
        log += check("steps go to the next sixteenth", LevelKeys.step(0.47, up: true) == 0.5 && LevelKeys.step(0.47, up: false) == 0.4375 && LevelKeys.step(0.5, up: true) == 0.5625, "")
        // Holding a key at the end: one bump there, not one for every repeat.
        k.show = was.1
        func bumps(_ key: LevelKeys.Key, _ times: Int, again: Bool = true) -> Int {
            let before = popups.bumps
            for i in 0..<times { _ = press(key, again: again && i > 0) }
            return popups.bumps - before
        }
        for (name, up, down) in [("volume", LevelKeys.Key.volumeUp, LevelKeys.Key.volumeDown), ("brightness", .brightnessUp, .brightnessDown)] {
            popups.clear(); out.volume = 0.5; screen = 0.5
            let held = [bumps(up, 60), bumps(up, 5, again: false), bumps(down, 60), bumps(down, 5, again: false), bumps(up, 3), bumps(down, 60)]
            log += check("\(name): held at full or at nothing, it bumps once", held == [1, 0, 1, 0, 0, 1], held)
            popups.clear()
            log += check("\(name): already at the end, once too", bumps(down, 30) == 1, "")
        }
        popups.clear(); out.volume = 0.5; screen = 0.5; k.show = { shown.append(($0, $1)) }
        // Left to macOS, so Brim must show nothing.
        shown = []
        let kept = (out, screen)
        var left = [press(.volumeUp, .option), press(.brightnessUp, .command), press(.brightnessDown, .control)]
        locked = true; left.append(press(.volumeUp)); locked = false
        out.volume = nil; left += [press(.volumeUp), press(.mute)]; out = kept.0 // a screen's speakers, over HDMI
        screen = nil; left.append(press(.brightnessUp)); screen = kept.1 // the lid is closed
        works = false; left.append(press(.brightnessUp))
        log += check("what Brim can't do is macOS's, without a second display", !left.contains(true) && shown.isEmpty && out == kept.0 && screen == kept.1, "\(left) \(shown)")
        return log
    }

    /// Presses a key for real, if this Mac lets tests: Brim has to get it, and nothing after Brim may. What it would change is pretend.
    private static func realKeys(_ check: (String, Bool, Any) -> String) -> String {
        let k = LevelKeys.shared, was = (k.mac, k.show)
        defer { k.stop(); (k.mac, k.show) = was }
        var level = 0.5, shown = 0
        k.show = { _, _ in shown += 1 }
        k.mac = .init(isLocked: { false }, output: { .init(current: .init(id: 1, name: "Pretend", uid: "p", symbol: "speaker"), volume: Float(level), muted: false, canMute: true) },
                      setVolume: { level = $0 }, toggleMute: {}, brightness: { nil }, setBrightness: { _ in false }, click: { _ in })
        guard AXIsProcessTrusted() else { return "SKIP pressing real keys: tests aren't allowed to on this Mac\n" }
        k.start()
        guard k.isOn else { return "FAIL macOS didn't let Brim hear the keys\n" }
        // Listens where macOS would get them next.
        final class After { var n = 0 }
        let after = After()
        let only = CGEventMask(1) << CGEventMask(NSEvent.EventType.systemDefined.rawValue)
        let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: only, callback: { _, _, e, me in
            if let n = NSEvent(cgEvent: e), n.type == .systemDefined, n.subtype.rawValue == 8, LevelKeys.read(n.data1) != nil { Unmanaged<After>.fromOpaque(me!).takeUnretainedValue().n += 1 }
            return Unmanaged.passUnretained(e)
        }, userInfo: Unmanaged.passUnretained(after).toOpaque())
        if let tap { CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes) }
        for state in [0xA, 0xB] {
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state << 8)), timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: 0, context: nil, subtype: 8, data1: state << 8, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        if let tap { CFMachPortInvalidate(tap) }
        return check("a real key press reaches Brim and stops there", level == 0.5625 && shown == 1 && tap != nil && after.n == 0, "level \(level), shown \(shown), \(after.n) got past")
    }
}
