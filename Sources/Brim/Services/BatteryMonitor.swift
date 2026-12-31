import Foundation
import IOKit.ps

/// Battery level and charger state, pushed by IOKit (no polling).
final class BatteryMonitor: ObservableObject {
    @Published private(set) var percent: Int?
    @Published private(set) var isCharging = false
    @Published private(set) var isPluggedIn = false
    /// True for a few seconds after the charger is connected.
    @Published private(set) var flash = false
    /// Before and after, whenever something changed.
    var changed: (Popups.Battery, Popups.Battery) -> Void = { _, _ in }
    private var source: CFRunLoopSource?
    private var started = false

    init() {
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<BatteryMonitor>.fromOpaque(ctx).takeUnretainedValue().update()
        }, ctx)?.takeRetainedValue() {
            source = src
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        }
        update()
        started = true
    }

    private func update() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            percent = nil
            return
        }
        let before = reading
        defer { if started, reading != before { changed(before, reading) } }
        var found = false
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            found = true
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            percent = max > 0 ? Int((Double(cur) / Double(max) * 100).rounded()) : cur
            isCharging = d[kIOPSIsChargingKey] as? Bool ?? false
            let plugged = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            if plugged && !isPluggedIn && started { showFlash() }
            isPluggedIn = plugged
        }
        if !found { percent = nil }
    }

    private var reading: Popups.Battery { .init(percent: percent, plugged: isPluggedIn) }

    /// Self-test only: pretend the charger state or the charge changed.
    func debugSet(plugged: Bool, charging: Bool, percent p: Int? = nil) {
        let before = reading
        if plugged && !isPluggedIn { showFlash() }
        isPluggedIn = plugged
        isCharging = charging
        if let p { percent = p }
        if reading != before { changed(before, reading) }
    }

    private func showFlash() {
        flash = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.flash = false }
    }
}
