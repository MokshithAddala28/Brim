import AudioToolbox
import CoreAudio
import Foundation

/// Small helpers around Core Audio's property calls.
enum CA {
    static func address(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: element)
    }

    static func has(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> Bool {
        var a = address(sel, scope)
        return AudioObjectHasProperty(obj, &a)
    }

    static func settable(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> Bool {
        var a = address(sel, scope)
        var ok: DarwinBoolean = false
        return AudioObjectHasProperty(obj, &a) && AudioObjectIsPropertySettable(obj, &a, &ok) == noErr && ok.boolValue
    }

    static func get<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, as _: T.Type) -> T? {
        var a = address(sel, scope)
        guard AudioObjectHasProperty(obj, &a) else { return nil }
        var size = UInt32(MemoryLayout<T>.size)
        let p = UnsafeMutableRawPointer.allocate(byteCount: MemoryLayout<T>.size, alignment: MemoryLayout<T>.alignment)
        defer { p.deallocate() }
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, p) == noErr else { return nil }
        return p.load(as: T.self)
    }

    @discardableResult
    static func set<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ value: T) -> Bool {
        var a = address(sel, scope)
        var v = value
        return AudioObjectSetPropertyData(obj, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v) == noErr
    }

    static func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> String? {
        var a = address(sel, scope)
        guard AudioObjectHasProperty(obj, &a) else { return nil }
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &value) == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }

    static func ids(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var a = address(sel, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(obj, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &list) == noErr else { return [] }
        return Array(list.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    /// Calls `block` on the main queue when the property changes. Returns a function that stops listening.
    static func listen(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                       _ block: @escaping () -> Void) -> () -> Void {
        var a = address(sel, scope)
        let listener: AudioObjectPropertyListenerBlock = { _, _ in block() }
        guard AudioObjectAddPropertyListenerBlock(obj, &a, .main, listener) == noErr else { return {} }
        return {
            var a = address(sel, scope)
            AudioObjectRemovePropertyListenerBlock(obj, &a, .main, listener)
        }
    }

    static let system = AudioObjectID(kAudioObjectSystemObject)
}

struct AudioDevice: Identifiable, Equatable {
    let id: AudioObjectID
    let name: String
    let uid: String
    /// SF Symbol for the kind of device.
    let symbol: String
}

/// Output and input devices: which is in use, its volume and mute, and switching.
/// Kept up to date by Core Audio's change notifications, so there's no polling.
final class AudioDevices: ObservableObject {
    enum Direction { case output, input
        var scope: AudioObjectPropertyScope { self == .output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput }
        var defaultSelector: AudioObjectPropertySelector {
            self == .output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice
        }
    }

    struct Side: Equatable {
        var devices: [AudioDevice] = []
        var current: AudioDevice?
        /// 0...1, nil if the device has no volume control (some HDMI and USB outputs).
        var volume: Float?
        var muted = false
        var canMute = false
    }

    @Published private(set) var output = Side()
    @Published private(set) var input = Side()

    private var stops: [() -> Void] = []
    private var deviceStops: [() -> Void] = []
    /// Input volume before Brim muted a microphone that has no mute switch of its own.
    private var savedInputVolume: Float?

    init() {
        stops.append(CA.listen(CA.system, kAudioHardwarePropertyDevices) { [weak self] in self?.reload() })
        stops.append(CA.listen(CA.system, kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in self?.reload() })
        stops.append(CA.listen(CA.system, kAudioHardwarePropertyDefaultInputDevice) { [weak self] in self?.reload() })
        reload()
    }

    deinit { (stops + deviceStops).forEach { $0() } }

    func side(_ d: Direction) -> Side { d == .output ? output : input }

    func reload() {
        let all = CA.ids(CA.system, kAudioHardwarePropertyDevices)
        output = Self.read(.output, all: all)
        input = Self.read(.input, all: all)
        if input.volume.map({ $0 > 0.001 }) == true { savedInputVolume = nil }
        // Follow the volume and mute of whichever devices are now in use.
        deviceStops.forEach { $0() }
        deviceStops = []
        for (dir, side) in [(Direction.output, output), (.input, input)] {
            guard let dev = side.current else { continue }
            for sel in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
                deviceStops.append(CA.listen(dev.id, sel, dir.scope) { [weak self] in self?.refreshLevels() })
            }
        }
    }

    private func refreshLevels() {
        for dir in [Direction.output, .input] {
            var s = side(dir)
            guard let dev = s.current else { continue }
            s.volume = Self.volume(dev.id, dir)
            s.muted = Self.muted(dev.id, dir)
            if dir == .output { if s != output { output = s } } else { if s != input { input = s } }
        }
    }

    private static func read(_ dir: Direction, all: [AudioObjectID]) -> Side {
        var s = Side()
        s.devices = all.compactMap { id in
            guard hasStreams(id, dir), let uid = CA.string(id, kAudioDevicePropertyDeviceUID),
                  !uid.hasPrefix(AppVolumes.uidPrefix) else { return nil }
            // Hidden helper devices (like other apps' private aggregates) don't belong in the list.
            if CA.get(id, kAudioDevicePropertyIsHidden, as: UInt32.self) == 1 { return nil }
            let name = CA.string(id, kAudioObjectPropertyName) ?? "Unknown"
            return AudioDevice(id: id, name: name, uid: uid, symbol: symbol(id, dir, name: name))
        }
        let cur = CA.get(CA.system, dir.defaultSelector, as: AudioObjectID.self) ?? 0
        s.current = s.devices.first { $0.id == cur }
        if let id = s.current?.id {
            s.volume = volume(id, dir)
            s.muted = muted(id, dir)
            s.canMute = CA.settable(id, kAudioDevicePropertyMute, dir.scope) || (dir == .input && s.volume != nil)
        }
        return s
    }

    private static func hasStreams(_ id: AudioObjectID, _ dir: Direction) -> Bool {
        var a = CA.address(kAudioDevicePropertyStreams, dir.scope)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr && size > 0
    }

    private static func symbol(_ id: AudioObjectID, _ dir: Direction, name: String) -> String {
        let transport = CA.get(id, kAudioDevicePropertyTransportType, as: UInt32.self) ?? 0
        let n = name.lowercased()
        if n.contains("airpods max") { return "airpodsmax" }
        if n.contains("airpods pro") { return "airpodspro" }
        if n.contains("airpods") { return "airpods" }
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "tv"
        case kAudioDeviceTransportTypeUSB: return dir == .input ? "mic" : "hifispeaker"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: return "waveform"
        default: break
        }
        if dir == .input { return "mic" }
        return n.contains("headphone") ? "headphones" : "speaker.wave.2"
    }

    private static func volume(_ id: AudioObjectID, _ dir: Direction) -> Float? {
        guard CA.settable(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, dir.scope) else { return nil }
        return CA.get(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, dir.scope, as: Float32.self)
    }

    private static func muted(_ id: AudioObjectID, _ dir: Direction) -> Bool {
        (CA.get(id, kAudioDevicePropertyMute, dir.scope, as: UInt32.self) ?? 0) != 0
    }

    // MARK: Changing things

    func select(_ device: AudioDevice, _ dir: Direction) {
        CA.set(CA.system, dir.defaultSelector, kAudioObjectPropertyScopeGlobal, device.id)
        if dir == .output, CA.settable(CA.system, kAudioHardwarePropertyDefaultSystemOutputDevice) {
            // Alert sounds follow, as they do when you pick an output in Control Center.
            CA.set(CA.system, kAudioHardwarePropertyDefaultSystemOutputDevice, kAudioObjectPropertyScopeGlobal, device.id)
        }
        reload()
    }

    func setVolume(_ v: Float, _ dir: Direction) {
        guard let dev = side(dir).current else { return }
        let v = max(0, min(1, v))
        CA.set(dev.id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, dir.scope, Float32(v))
        // Turning it up unmutes, like the volume keys do.
        if v > 0, side(dir).muted, CA.settable(dev.id, kAudioDevicePropertyMute, dir.scope) {
            CA.set(dev.id, kAudioDevicePropertyMute, dir.scope, UInt32(0))
        }
        if dir == .input && v > 0.001 { savedInputVolume = nil }
        refreshLevels()
    }

    func toggleMute(_ dir: Direction) {
        let s = side(dir)
        guard let dev = s.current else { return }
        if CA.settable(dev.id, kAudioDevicePropertyMute, dir.scope) {
            CA.set(dev.id, kAudioDevicePropertyMute, dir.scope, UInt32(s.muted ? 0 : 1))
        } else if dir == .input, let v = s.volume {
            // Many built-in microphones have no mute switch: turn the level down and remember it.
            let next = Self.pressMute(level: v, saved: savedInputVolume)
            savedInputVolume = next.saved
            CA.set(dev.id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, dir.scope, Float32(next.level))
        }
        refreshLevels()
    }

    /// The level after pressing the button. The one from before is unknown if Brim was restarted
    /// or another microphone was used in between; it still has to come back on.
    static func pressMute(level: Float, saved: Float?) -> (level: Float, saved: Float?) {
        level < 0.001 ? (saved ?? 0.75, nil) : (0, level)
    }

    /// Shows as muted: the device's own mute, or a microphone turned all the way down.
    func isSilenced(_ dir: Direction) -> Bool {
        let s = side(dir)
        return s.muted || (dir == .input && (s.volume ?? 1) < 0.001)
    }
}
