import AppKit

/// The closed notch's pop-ups, fed with made-up changes: the Mac's own volume and brightness are never touched.
enum SelfTestPopups {
    static func run(_ parts: [String], vm: NotchViewModel) -> String {
        func check(_ name: String, _ ok: Bool, _ got: Any = "") -> String { "\(ok ? "PASS" : "FAIL") \(name)\(ok ? "" : ": \(got)")\n" }
        let speakers = AudioDevice(id: 1, name: "MacBook Speakers", uid: "a", symbol: "speaker.wave.2")
        let pods = AudioDevice(id: 2, name: "Sample Buds", uid: "b", symbol: "airpodspro")
        func side(_ d: AudioDevice, _ v: Float?, muted: Bool = false) -> AudioDevices.Side { .init(devices: [speakers, pods], current: d, volume: v, muted: muted, canMute: true) }

        switch parts.first ?? "" {
        case "volume": // popup volume <from> <to> [muted]
            vm.soundChanged(from: side(speakers, Float(parts[1])), to: side(speakers, Float(parts[2]), muted: parts.count > 3))
        case "brightness": vm.popups.show(Popups.brightness(Double(parts[1]) ?? 0.5))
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
            log += check("muting shows", Popups.sound(from: side(speakers, 0.5), to: side(speakers, 0.5, muted: true))?.text == "Muted")
            let json = #"{"SPBluetoothDataType":[{"controller_properties":{},"device_connected":[{"A Mouse":{"device_batteryLevelMain":"50%"}},{"Sample Buds":{"device_batteryLevelCase":"10%","device_batteryLevelLeft":"82%","device_batteryLevelRight":"79%","device_minorType":"Headphones"}},{"Old Headset":{"device_minorType":"Headphones"}}],"device_not_connected":[{"Other Buds":{"device_batteryLevelLeft":"5%"}}]}]}"#
            func level(_ n: String) -> Int? { HeadphoneBattery.level(of: n, in: Data(json.utf8)) }
            log += check("headphone battery is the emptier side, without the case", level("Sample Buds") == 79 && level("A Mouse") == 50 && level("Old Headset") == nil && level("Other Buds") == nil)
            // Brightness: keys, the light in the room, dimming when nobody's there.
            var w = BrightnessWatch(); w.start(at: 0.5)
            let key = (1...4).map { w.changed(to: 0.5 + 0.0156 * Double($0), at: 100 + 0.05 * Double($0), idle: 0.1) }
            log += check("a brightness key shows the pop-up", key.last == true, key)
            w = BrightnessWatch(); w.start(at: 0.5)
            let room = (1...60).map { w.changed(to: 0.5 + 0.005 * Double($0), at: 100 + 0.06 * Double($0), idle: 0.2) }
            log += check("the light in the room doesn't", !room.contains(true))
            w = BrightnessWatch(); w.start(at: 0.8)
            let dim = (1...10).map { w.changed(to: 0.8 - 0.05 * Double($0), at: 100 + 0.03 * Double($0), idle: 60) }
            let back = (1...10).map { w.changed(to: 0.3 + 0.05 * Double($0), at: 130 + 0.03 * Double($0), idle: 0) }
            let after = w.changed(to: 0.74, at: 135, idle: 0)
            log += check("dimming by itself and coming back doesn't, the next key does", !dim.contains(true) && !back.contains(true) && after, "\(dim) \(back) \(after)")
            return log
        default: return "unknown popup \(parts)\n"
        }
        return ""
    }
}
