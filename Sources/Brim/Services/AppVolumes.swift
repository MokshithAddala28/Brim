import AppKit
import CoreAudio

/// An app that is making sound (or whose volume Brim is changing).
struct AudioApp: Identifiable, Equatable {
    /// Bundle identifier, or "pid:N" for a process without one.
    let id: String
    let name: String
    let pid: pid_t
    /// Core Audio's objects for the app's processes (helpers like WebKit's included).
    var objects: [AudioObjectID]
    var isPlaying: Bool
}

/// Per-app volume (macOS 14.4 or later).
///
/// An app left at 100% is never touched. For an app turned down, Brim asks Core Audio
/// for a "process tap" that silences the app's own output and hands Brim its sound,
/// which Brim plays to the same speakers at the chosen level. The tap and its private
/// device belong to Brim's process: if Brim quits or crashes, macOS removes them and
/// every app plays at full level again. Sound is never recorded, saved or sent.
///
/// This needs the System Audio Recording permission. Without it a tap would hand Brim
/// silence while still muting the app, so no tap is made until the permission is granted.
final class AppVolumes: ObservableObject {
    static let uidPrefix = "local.brim.volume."
    static let shared = AppVolumes()

    enum Access: Equatable { case unsupported, granted, denied, unknown }

    @Published private(set) var apps: [AudioApp] = []
    /// Only apps not at 100%.
    @Published private(set) var gains: [String: Float] = [:]
    @Published private(set) var access: Access = .unknown
    /// Shown under the list when a tap couldn't be made.
    @Published private(set) var problem: String?

    /// True while the Sound tab is open: keeps the list fresh.
    var isVisible = false { didSet { if isVisible != oldValue { updateTimer(); if isVisible { refresh() } } } }

    private var taps: [String: AnyObject] = [:]
    private var timer: Timer?
    private var outputStop: (() -> Void)?
    private var icons: [String: NSImage] = [:]
    private let ownPID = getpid()
    private var beforeMute: [String: Float] = [:]
    private var asking = false
    private var lastAccessCheck = Date.distantPast

    static var isSupported: Bool {
        if #available(macOS 14.4, *) { return true }
        return false
    }

    private init() {
        access = Self.isSupported ? Permission.status() : .unsupported
        // A new output device (headphones plugged in, AirPods connected): move the taps there.
        outputStop = CA.listen(CA.system, kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in self?.rebuildAll() }
    }

    deinit { outputStop?(); removeAllTaps() }

    // MARK: Public

    func gain(for app: AudioApp) -> Float { gains[app.id] ?? 1 }

    func icon(for app: AudioApp) -> NSImage? {
        if let i = icons[app.id] { return i }
        let i = NSRunningApplication(processIdentifier: app.pid)?.icon
        icons[app.id] = i
        return i
    }

    /// Sets an app's level. 1 means "leave the app alone". Does nothing until the
    /// permission is granted (see `requestAccess`).
    func setGain(_ value: Float, for app: AudioApp) {
        guard Self.isSupported, access == .granted else { return }
        apply(max(0, min(1, value)), app)
    }

    /// Mutes an app, or puts it back where it was.
    func toggleMute(_ app: AudioApp) {
        let g = gain(for: app)
        if g > 0 {
            beforeMute[app.id] = g
            setGain(0, for: app)
        } else {
            setGain(beforeMute.removeValue(forKey: app.id) ?? 1, for: app)
        }
    }

    /// Shows macOS's System Audio Recording prompt (once at a time).
    func requestAccess() {
        guard Self.isSupported, access != .granted, !asking else { return }
        asking = true
        Permission.request { [weak self] ok in
            guard let self else { return }
            self.asking = false
            self.access = ok ? .granted : Permission.status()
            self.refresh()
        }
    }

    /// Back to 100% for every app (also used when the feature is switched off).
    func resetAll() {
        removeAllTaps()
        gains = [:]
        beforeMute = [:]
        problem = nil
        updateTimer()
        refresh()
    }

    func recheckAccess() {
        guard Self.isSupported else { return }
        access = Permission.status()
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Process list

    func refresh() {
        guard Self.isSupported else { return }
        // Permission taken away in System Settings while apps are turned down: their taps
        // would now carry silence, so give every app its sound back straight away.
        if !gains.isEmpty, Date().timeIntervalSince(lastAccessCheck) > 3 {
            lastAccessCheck = Date()
            access = Permission.status()
            if access != .granted {
                removeAllTaps()
                gains = [:]
                problem = "System Audio Recording was turned off, so every app is back at full volume."
            }
        }
        if #available(macOS 14.4, *) {
            let found = readApps()
            // Apps turned down stay listed while they're quiet, so they can be turned back up.
            var list = found
            for id in gains.keys where !list.contains(where: { $0.id == id }) {
                if let tap = taps[id] as? VolumeTap { list.append(tap.app) }
            }
            list.sort { a, b in
                if a.isPlaying != b.isPlaying { return a.isPlaying }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
            if list != apps { apps = list }
            // A turned-down app started a new helper process (a new browser tab, say): include it.
            for app in found {
                guard let g = gains[app.id], let tap = taps[app.id] as? VolumeTap else { continue }
                if Set(tap.app.objects) != Set(app.objects) { makeTap(app, gain: g) }
            }
        }
    }

    @available(macOS 14.4, *)
    private func readApps() -> [AudioApp] {
        var byApp: [String: AudioApp] = [:]
        for obj in CA.ids(CA.system, kAudioHardwarePropertyProcessObjectList) {
            guard let pid = CA.get(obj, kAudioProcessPropertyPID, as: pid_t.self), pid > 0, pid != ownPID else { continue }
            let playing = (CA.get(obj, kAudioProcessPropertyIsRunningOutput, as: UInt32.self) ?? 0) != 0
            let owner = Self.responsiblePID(pid)
            guard owner != ownPID,
                  let running = NSRunningApplication(processIdentifier: owner) ?? NSRunningApplication(processIdentifier: pid),
                  let name = running.localizedName else { continue }
            let key = running.bundleIdentifier ?? "pid:\(running.processIdentifier)"
            if var a = byApp[key] {
                a.objects.append(obj)
                a.isPlaying = a.isPlaying || playing
                byApp[key] = a
            } else {
                byApp[key] = AudioApp(id: key, name: name, pid: running.processIdentifier, objects: [obj], isPlaying: playing)
            }
        }
        // Only apps playing now, plus the ones Brim is turning down.
        return byApp.values.filter { $0.isPlaying || gains[$0.id] != nil }
    }

    /// The app a helper process works for (Safari for its WebKit processes, for example).
    private static func responsiblePID(_ pid: pid_t) -> pid_t {
        typealias Fn = @convention(c) (pid_t) -> pid_t
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return pid }
        let r = unsafeBitCast(sym, to: Fn.self)(pid)
        return r > 0 ? r : pid
    }

    // MARK: Taps

    private func apply(_ g: Float, _ app: AudioApp) {
        problem = nil
        if g >= 0.995 {
            removeTap(app.id)
            gains[app.id] = nil
        } else {
            gains[app.id] = g
            if #available(macOS 14.4, *), let tap = taps[app.id] as? VolumeTap, Set(tap.app.objects) == Set(app.objects) {
                tap.gain.target = g
            } else {
                makeTap(app, gain: g)
            }
        }
        updateTimer()
    }

    private func makeTap(_ app: AudioApp, gain: Float) {
        guard #available(macOS 14.4, *) else { return }
        removeTap(app.id)
        guard let out = CA.get(CA.system, kAudioHardwarePropertyDefaultOutputDevice, as: AudioObjectID.self),
              let uid = CA.string(out, kAudioDevicePropertyDeviceUID) else {
            fail(app, "No sound output to play \(app.name) through.")
            return
        }
        do {
            taps[app.id] = try VolumeTap(app: app, outputUID: uid, gain: gain)
        } catch {
            fail(app, "Couldn't change \(app.name)'s volume (\(error.localizedDescription)).")
        }
    }

    /// A tap that couldn't be made leaves the app at full volume, never silent.
    private func fail(_ app: AudioApp, _ message: String) {
        gains[app.id] = nil
        problem = message
    }

    private func removeTap(_ id: String) {
        if #available(macOS 14.4, *) { (taps[id] as? VolumeTap)?.stop() }
        taps[id] = nil
    }

    private func removeAllTaps() {
        for id in Array(taps.keys) { removeTap(id) }
    }

    private func rebuildAll() {
        guard #available(macOS 14.4, *) else { return }
        for (id, g) in gains {
            if let tap = taps[id] as? VolumeTap { makeTap(tap.app, gain: g) }
        }
    }

    private func updateTimer() {
        let needed = isVisible || !gains.isEmpty
        if needed && timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
            timer?.tolerance = 0.3
        } else if !needed {
            timer?.invalidate()
            timer = nil
        }
    }

    // MARK: Permission

    /// The System Audio Recording permission. macOS has no public call to read it, so
    /// this asks the privacy system directly; if that ever goes away, it reads as
    /// "unknown" and macOS shows its own prompt.
    enum Permission {
        private static let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
        private static let service = "kTCCServiceAudioCapture" as CFString

        static func status() -> Access {
            typealias Fn = @convention(c) (CFString, CFDictionary?) -> Int32
            guard let tcc, let sym = dlsym(tcc, "TCCAccessPreflight") else { return .unknown }
            switch unsafeBitCast(sym, to: Fn.self)(service, nil) {
            case 0: return .granted
            case 1: return .denied
            default: return .unknown
            }
        }

        static func request(_ done: @escaping (Bool) -> Void) {
            typealias Fn = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
            guard let tcc, let sym = dlsym(tcc, "TCCAccessRequest") else { done(false); return }
            NSApp.activate(ignoringOtherApps: true)
            unsafeBitCast(sym, to: Fn.self)(service, nil) { ok in DispatchQueue.main.async { done(ok) } }
        }
    }
}

/// Level shared with the audio thread. Plain floats: a torn read can't happen on
/// 32-bit values, and the audio thread only ever reads `target`.
final class GainBox {
    var target: Float
    var current: Float
    init(_ g: Float) { target = g; current = g }
}

/// One app's tap, its private device, and the audio callback that plays it back.
@available(macOS 14.4, *)
final class VolumeTap {
    let app: AudioApp
    let gain: GainBox
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "Brim volume", qos: .userInteractive)

    struct Failure: LocalizedError {
        let step: String; let status: OSStatus
        var errorDescription: String? { "\(step) failed, \(status)" }
    }

    init(app: AudioApp, outputUID: String, gain: Float) throws {
        self.app = app
        self.gain = GainBox(gain)
        do { try start(outputUID) } catch { stop(); throw error }
    }

    private func start(_ outputUID: String) throws {
        let desc = CATapDescription(stereoMixdownOfProcesses: app.objects)
        desc.uuid = UUID()
        desc.name = "Brim volume for \(app.name)"
        desc.isPrivate = true
        desc.muteBehavior = .mutedWhenTapped
        var status = AudioHardwareCreateProcessTap(desc, &tapID)
        guard status == noErr else { throw Failure(step: "Making the tap", status: status) }

        // Brim mixes plain 32-bit float audio only; anything else is left alone.
        guard let fmt = CA.get(tapID, kAudioTapPropertyFormat, as: AudioStreamBasicDescription.self),
              fmt.mFormatID == kAudioFormatLinearPCM, fmt.mFormatFlags & kAudioFormatFlagIsFloat != 0, fmt.mBitsPerChannel == 32 else {
            throw Failure(step: "Reading the tap's format", status: -1)
        }

        let device: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Brim volume",
            kAudioAggregateDeviceUIDKey: AppVolumes.uidPrefix + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        status = AudioHardwareCreateAggregateDevice(device as CFDictionary, &deviceID)
        guard status == noErr else { throw Failure(step: "Making the playback device", status: status) }

        let box = gain
        status = AudioDeviceCreateIOProcIDWithBlock(&procID, deviceID, queue) { _, input, _, output, _ in
            VolumeTap.render(input, output, box)
        }
        guard status == noErr else { throw Failure(step: "Starting playback", status: status) }
        guard Self.useOnlyLastInput(deviceID, procID) else { throw Failure(step: "Leaving the microphone off", status: -1) }
        status = AudioDeviceStart(deviceID, procID)
        guard status == noErr else { throw Failure(step: "Starting playback", status: status) }
    }

    func stop() {
        if deviceID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(deviceID, procID)
                AudioDeviceDestroyIOProcID(deviceID, procID)
            }
            AudioHardwareDestroyAggregateDevice(deviceID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        deviceID = kAudioObjectUnknown
        tapID = kAudioObjectUnknown
    }

    deinit { stop() }

    /// The device's inputs are the output device's own microphone, if it has one, then
    /// the app's sound last. Tells Core Audio to run only that last one, so the
    /// microphone is never switched on. False if that can't be set.
    static func useOnlyLastInput(_ device: AudioObjectID, _ proc: AudioDeviceIOProcID?) -> Bool {
        guard let proc else { return false }
        var a = CA.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &a, 0, nil, &size) == noErr else { return false }
        let n = Int(size) / MemoryLayout<AudioStreamID>.size
        if n <= 1 { return true } // only the app's sound: nothing to turn off
        // AudioHardwareIOProcStreamUsage: the IOProc, a count, then one on/off flag per stream.
        let flags = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn) ?? 12
        let bytes = flags + n * MemoryLayout<UInt32>.size
        let p = UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: 8)
        defer { p.deallocate() }
        p.storeBytes(of: unsafeBitCast(proc, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        p.storeBytes(of: UInt32(n), toByteOffset: MemoryLayout<UnsafeMutableRawPointer>.size, as: UInt32.self)
        for i in 0..<n { p.storeBytes(of: UInt32(i == n - 1 ? 1 : 0), toByteOffset: flags + i * 4, as: UInt32.self) }
        var u = CA.address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
        return AudioObjectSetPropertyData(device, &u, 0, nil, UInt32(bytes), p) == noErr
    }

    /// Audio thread: copies the app's stereo sound to the speakers at the chosen level.
    /// Left and right go to the first two output channels (both mixed for a mono
    /// output); other channels stay silent. The level glides over each buffer so a
    /// change never clicks. No allocation, no locks.
    static func render(_ input: UnsafePointer<AudioBufferList>, _ output: UnsafeMutablePointer<AudioBufferList>, _ box: GainBox) {
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outs = UnsafeMutableAudioBufferListPointer(output)
        for b in outs { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }

        // Input: the app's stereo mix is the last buffer (any before it are the output device's microphone).
        guard let b = ins.last, let d = b.mData, b.mNumberChannels > 0 else { box.current = box.target; return }
        let inStride = Int(b.mNumberChannels)
        let inFrames = Int(b.mDataByteSize) / (4 * inStride)
        let l = d.assumingMemoryBound(to: Float.self)
        let r = inStride >= 2 ? l + 1 : l

        let g0 = box.current, g1 = box.target
        box.current = g1

        // Output: first two channels across the buffers.
        var totalOut = 0
        for b in outs { totalOut += Int(b.mNumberChannels) }
        var channel = 0
        for b in outs {
            guard let d = b.mData, b.mNumberChannels > 0 else { channel += Int(b.mNumberChannels); continue }
            let ch = Int(b.mNumberChannels)
            let p = d.assumingMemoryBound(to: Float.self)
            let frames = min(inFrames, Int(b.mDataByteSize) / (4 * ch))
            guard frames > 0 else { channel += ch; continue }
            let step = (g1 - g0) / Float(frames)
            for c in 0..<ch {
                let k = channel + c
                if k > 1 { break }
                for f in 0..<frames {
                    let g = g0 + step * Float(f)
                    let s: Float
                    if totalOut == 1 {
                        s = (l[f * inStride] + r[f * inStride]) * 0.5
                    } else {
                        s = k == 0 ? l[f * inStride] : r[f * inStride]
                    }
                    p[f * ch + c] = s * g
                }
            }
            channel += ch
        }
    }
}
