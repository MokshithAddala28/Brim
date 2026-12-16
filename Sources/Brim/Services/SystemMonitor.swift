import Foundation
import IOKit

/// One reading in the graph.
struct Sample: Equatable {
    let time: TimeInterval
    let value: Double
}

/// CPU, GPU and memory use. Reads once a second while something on screen shows it,
/// and every 2 seconds otherwise (if the System tab is on), so the graph already has
/// the last minute when you open it. One reading takes about 0.04 ms.
final class SystemMonitor: ObservableObject {
    /// 0...1, all cores together.
    @Published private(set) var cpu: Double = 0
    /// 0...1, or nil if this Mac's graphics driver doesn't report it.
    @Published private(set) var gpu: Double?
    @Published private(set) var memoryUsed: UInt64 = 0
    let memoryTotal = ProcessInfo.processInfo.physicalMemory
    /// Last minute, oldest first.
    @Published private(set) var cpuHistory: [Sample] = []
    @Published private(set) var gpuHistory: [Sample] = []
    static let window: TimeInterval = 60

    var memory: Double { memoryTotal > 0 ? min(1, Double(memoryUsed) / Double(memoryTotal)) : 0 }

    /// Set by the view model: true while the System tab or a system card is showing.
    var isActive = false { didSet { if isActive != oldValue { reschedule(); if isActive { sample() } } } }
    /// Set by the view model: keep reading in the background (the System tab or the Large page is on).
    var keepsHistory = false { didSet { if keepsHistory != oldValue { reschedule() } } }

    private let host = mach_host_self()
    private var timer: Timer?
    private var lastTicks: (busy: UInt64, total: UInt64)?

    private func reschedule() {
        timer?.invalidate()
        timer = nil
        let interval: TimeInterval? = isActive ? 1 : (keepsHistory ? 2 : nil)
        guard let interval else {
            // Nothing wants it: forget the old minute rather than show a stale one later.
            cpuHistory = []; gpuHistory = []; lastTicks = nil
            return
        }
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in self?.sample() }
        timer?.tolerance = interval * 0.25
    }

    func sample() {
        let now = Date().timeIntervalSinceReferenceDate
        if let c = cpuLoad() { cpu = c; append(c, now, to: &cpuHistory) }
        gpu = Self.gpuUtilization()
        if let g = gpu { append(g, now, to: &gpuHistory) }
        if let m = usedMemory() { memoryUsed = m }
    }

    private func append(_ v: Double, _ t: TimeInterval, to a: inout [Sample]) {
        // Two readings a moment apart (the page just opened) would draw a spike: keep the newer.
        if let last = a.last, t - last.time < 0.5 { a.removeLast() }
        a.append(Sample(time: t, value: v))
        if let i = a.firstIndex(where: { $0.time >= t - Self.window - 2 }), i > 0 { a.removeFirst(i) }
    }

    /// Share of time the CPU was busy since the last call (the first call measures since boot).
    private func cpuLoad() -> Double? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks // user, system, idle, nice
        let busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3)
        let total = busy + UInt64(t.2)
        defer { lastTicks = (busy, total) }
        guard let last = lastTicks, total > last.total, busy >= last.busy else {
            return total > 0 ? Double(busy) / Double(total) : nil
        }
        return min(1, Double(busy - last.busy) / Double(total - last.total))
    }

    /// "Memory Used" as Activity Monitor counts it: app memory + wired + compressed.
    private func usedMemory() -> UInt64? {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let anon = UInt64(vm.internal_page_count), purgeable = UInt64(vm.purgeable_count)
        let app = anon > purgeable ? anon - purgeable : 0
        let pages = app + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)
        return pages * UInt64(vm_kernel_page_size)
    }

    /// The graphics driver's own busy figure (the one Activity Monitor's GPU History uses).
    /// Works on Apple silicon and Intel without special permissions. Busiest GPU wins.
    static func gpuUtilization() -> Double? {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iter) }
        var best: Double?
        while true {
            let service = IOIteratorNext(iter)
            if service == 0 { break }
            defer { IOObjectRelease(service) }
            guard let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? [String: Any],
                  let value = (stats["Device Utilization %"] ?? stats["GPU Activity(%)"]) as? NSNumber else { continue }
            best = max(best ?? 0, min(1, value.doubleValue / 100))
        }
        return best
    }

    static func bytes(_ b: UInt64) -> String {
        let gb = Double(b) / 1_073_741_824
        return gb >= 10 ? String(format: "%.0f GB", gb) : String(format: "%.1f GB", gb)
    }
}
