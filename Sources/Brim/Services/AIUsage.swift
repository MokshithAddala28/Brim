import Foundation

/// Reads Claude Code's local session logs (~/.claude/projects/**/*.jsonl) and
/// totals token usage for today and for the rolling 5-hour window.
/// Everything stays on this Mac.
final class AIUsage: ObservableObject {
    struct Totals: Equatable {
        var input = 0, output = 0, cacheRead = 0, cacheWrite = 0, messages = 0
        var total: Int { input + output + cacheRead + cacheWrite }
    }

    @Published private(set) var today = Totals()
    @Published private(set) var window = Totals()
    @Published private(set) var available = false
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var scanning = false
    private let queue = DispatchQueue(label: "brim.ai-usage", qos: .utility)

    func refresh() {
        if let last = lastUpdated, Date().timeIntervalSince(last) < 20 { return }
        guard !scanning else { return }
        scanning = true
        queue.async {
            let r = Self.scan()
            DispatchQueue.main.async {
                self.available = r.available
                self.today = r.today
                self.window = r.window
                self.lastUpdated = Date()
                self.scanning = false
            }
        }
    }

    private static func roots() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var r = [home.appendingPathComponent(".claude/projects"), home.appendingPathComponent(".config/claude/projects")]
        if let env = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !env.isEmpty {
            r.insert(URL(fileURLWithPath: env).appendingPathComponent("projects"), at: 0)
        }
        return r
    }

    private static func scan() -> (available: Bool, today: Totals, window: Totals) {
        let fm = FileManager.default
        let now = Date()
        let startOfDay = Calendar.current.startOfDay(for: now)
        let windowStart = now.addingTimeInterval(-5 * 3600)
        let cutoff = min(startOfDay, windowStart)
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let iso = ISO8601DateFormatter()

        var today = Totals(), window = Totals()
        var seen = Set<String>()
        var available = false

        for root in roots() {
            guard fm.fileExists(atPath: root.path),
                  let en = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            available = true
            for case let url as URL in en where url.pathExtension == "jsonl" {
                guard let mod = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                      mod >= cutoff,
                      let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                text.enumerateLines { line, _ in
                    guard line.contains("\"usage\""),
                          let data = line.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let ts = obj["timestamp"] as? String,
                          let date = isoFrac.date(from: ts) ?? iso.date(from: ts),
                          date >= cutoff,
                          let msg = obj["message"] as? [String: Any],
                          let u = msg["usage"] as? [String: Any] else { return }
                    let key = "\(msg["id"] as? String ?? "")|\(obj["requestId"] as? String ?? "")"
                    if key != "|" {
                        if seen.contains(key) { return }
                        seen.insert(key)
                    }
                    func n(_ k: String) -> Int { (u[k] as? NSNumber)?.intValue ?? 0 }
                    func add(_ t: inout Totals) {
                        t.input += n("input_tokens")
                        t.output += n("output_tokens")
                        t.cacheRead += n("cache_read_input_tokens")
                        t.cacheWrite += n("cache_creation_input_tokens")
                        t.messages += 1
                    }
                    if date >= startOfDay { add(&today) }
                    if date >= windowStart { add(&window) }
                }
            }
        }
        return (available, today, window)
    }

    static func compact(_ n: Int) -> String {
        switch n {
        case 1_000_000...: return String(format: "%.1fM", Double(n) / 1_000_000)
        case 1_000...: return String(format: "%.1fK", Double(n) / 1_000)
        default: return "\(n)"
        }
    }
}
