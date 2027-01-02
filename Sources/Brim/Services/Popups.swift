import SwiftUI

/// A short message in the closed notch: volume, brightness, battery, headphones.
/// One at a time, and a newer one takes over.
final class Popups: ObservableObject {
    enum Kind: Equatable { case volume, brightness, lowBattery, charged, headphones, timer, color, event }

    struct Popup: Equatable {
        var kind: Kind
        var symbol: String
        /// Beside the camera, on the right. Empty shows a tick.
        var text = ""
        /// How full the line along the notch's brim is.
        var level: Double?
        /// Under the camera.
        var title: String?
        var tint = Color.white
        /// How much of the symbol is lit: a speaker's waves.
        var lit = 1.0

        /// Something you're changing with a key, rather than news.
        var isLevel: Bool { kind == .volume || kind == .brightness }
    }

    @Published private(set) var current: Popup?
    /// Goes up when a level gets to the very end: it bumps into it, once.
    @Published private(set) var bumps = 0
    private var bumped = false
    private var hide: DispatchWorkItem?

    func show(_ p: Popup, for seconds: Double = 1.6, atEnd: Bool = false) {
        // Not again while the key is held there, or pressed some more, until the level has moved away or this has gone.
        if !atEnd || current?.kind != p.kind { bumped = false } else if !bumped { bumped = true; bumps += 1 }
        if current != p { current = p }
        hide?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.current = nil }
        hide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    func clear() {
        hide?.cancel()
        if current != nil { current = nil }
    }

    // MARK: What deserves one

    /// Headphones show themselves instead of a speaker.
    static func volume(_ level: Double, muted: Bool, on d: AudioDevice? = nil) -> Popup {
        let off = muted || level < 0.005
        let symbol = off ? "speaker.slash.fill" : d.flatMap { isHeadphones($0) ? $0.symbol : nil } ?? "speaker.wave.3.fill"
        return Popup(kind: .volume, symbol: symbol, text: off ? "Muted" : percent(level), level: level, tint: .white.opacity(off ? 0.4 : 1), lit: off ? 1 : level)
    }

    static func brightness(_ level: Double) -> Popup {
        Popup(kind: .brightness, symbol: "sun.max.fill", text: percent(level), level: level)
    }

    static func headphones(_ d: AudioDevice, battery: Int? = nil) -> Popup {
        Popup(kind: .headphones, symbol: d.symbol, text: battery.map { "\($0)%" } ?? "", level: battery.map { Double($0) / 100 },
              title: d.name, tint: (battery ?? 100) <= 20 ? .red : .green)
    }

    private static func percent(_ level: Double) -> String { "\(Int((level * 100).rounded()))%" }

    static func isHeadphones(_ d: AudioDevice) -> Bool { ["headphones", "airpods", "airpodspro", "airpodsmax"].contains(d.symbol) }

    /// The sound moved to headphones.
    static func sound(from old: AudioDevices.Side, to new: AudioDevices.Side) -> Popup? {
        guard let d = new.current, let was = old.current, was.uid != d.uid, isHeadphones(d) else { return nil }
        return headphones(d)
    }

    struct Battery: Equatable {
        var percent: Int?
        var plugged = false
    }

    /// Once at 20% and once at 10%, and when it's full.
    static func battery(from old: Battery, to new: Battery) -> Popup? {
        guard let was = old.percent, let now = new.percent else { return nil }
        if !new.plugged, let mark = [10, 20].first(where: { now <= $0 && was > $0 }) {
            return Popup(kind: .lowBattery, symbol: "battery.25", text: "\(now)%", level: Double(now) / 100,
                         title: mark == 10 ? "Time to plug in" : "Battery is getting low", tint: .red)
        }
        if new.plugged, old.plugged, now == 100, was < 100 {
            return Popup(kind: .charged, symbol: "battery.100", text: "100%", level: 1, title: "All charged up", tint: .green)
        }
        return nil
    }
}

/// How full a pair of Bluetooth headphones is, from macOS's own System Information tool.
enum HeadphoneBattery {
    /// Answers on the main thread; nil if macOS doesn't know.
    static func read(_ name: String, _ done: @escaping (Int?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            p.arguments = ["SPBluetoothDataType", "-json"]
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return DispatchQueue.main.async { done(nil) } }
            let found = level(of: name, in: pipe.fileHandleForReading.readDataToEndOfFile())
            DispatchQueue.main.async { done(found) }
        }
    }

    /// The emptier of the two sides; the case doesn't count.
    static func level(of name: String, in json: Data) -> Int? {
        guard let all = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let parts = all["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        for d in parts.flatMap({ $0["device_connected"] as? [[String: Any]] ?? [] }) {
            guard let info = d[name] as? [String: Any] else { continue }
            return info.filter { $0.key.hasPrefix("device_batteryLevel") && !$0.key.hasSuffix("Case") }
                .compactMap { ($0.value as? String).flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "% "))) } }.min()
        }
        return nil
    }
}
