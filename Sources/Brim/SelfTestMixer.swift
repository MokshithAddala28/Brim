import AppKit
import CoreAudio

/// Self-test for per-app volume: `mixer <pid>` with a process already playing a steady tone.
/// Measures the tone's level straight from the app, then what Brim plays back at 25%, 60%
/// and 0%, then checks that 100% removes the tap. The output device is muted while it runs
/// (taps hear sound before the device's own volume), and put back afterwards.
enum SelfTestMixer {
    static func run(_ parts: [String], log: @escaping (String) -> Void) {
        guard #available(macOS 14.4, *) else { log("mixer: needs macOS 14.4\n"); return }
        guard parts.count > 1, let pid = pid_t(parts[1]) else { log("mixer: give a pid\n"); return }
        let mixer = AppVolumes.shared
        func check(_ name: String, _ ok: Bool) { log("\(ok ? "PASS" : "FAIL") mixer: \(name)\n") }

        waitForAccess(mixer, tries: 120) { granted in
            guard granted else { log("mixer: System Audio Recording not allowed (\(mixer.access)); nothing measured\n"); return }
            guard let obj = processObject(pid), let own = processObject(getpid()) ?? Optional(0) else {
                log("mixer: pid \(pid) isn't playing sound\n"); return
            }
            // Silence the speakers for the test, and always put them back.
            let out = CA.get(CA.system, kAudioHardwarePropertyDefaultOutputDevice, as: AudioObjectID.self) ?? 0
            let wasMuted = CA.get(out, kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, as: UInt32.self)
            CA.set(out, kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, UInt32(1))
            func restore() { if let wasMuted { CA.set(out, kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, wasMuted) } }

            let app = AudioApp(id: "selftest.tone", name: "tone", pid: pid, objects: [obj], isPlaying: true)
            measure([obj]) { base in
                log("mixer: tone level from the app \(fmt(base))\n")
                guard let base, base > 0.0005 else { check("the tone is audible to a tap", false); restore(); return }
                mixer.setGain(0.25, for: app)
                check("a tap was made without a problem", mixer.problem == nil && mixer.gains["selftest.tone"] == 0.25)
                after(1) {
                    let brim = processObject(getpid()) ?? own
                    measure([brim]) { r25 in
                        let ratio25 = (r25 ?? 0) / base
                        log("mixer: Brim plays it back at \(fmt(r25)) = \(String(format: "%.2f", ratio25)) of the original\n")
                        check("25% plays at a quarter", abs(ratio25 - 0.25) < 0.05)
                        mixer.setGain(0.6, for: app)
                        after(0.5) {
                            measure([brim]) { r60 in
                                let ratio60 = (r60 ?? 0) / base
                                log("mixer: at 60% \(String(format: "%.2f", ratio60))\n")
                                check("changing the level needs no new tap", abs(ratio60 - 0.6) < 0.08)
                                mixer.setGain(0, for: app)
                                after(0.5) {
                                    measure([brim]) { r0 in
                                        log("mixer: at 0% \(fmt(r0))\n")
                                        check("0% is silent", (r0 ?? 1) < base * 0.01)
                                        mixer.setGain(1, for: app)
                                        after(0.5) {
                                            check("100% removes the tap", mixer.gains.isEmpty)
                                            measure([brim]) { r100 in
                                                check("Brim plays nothing once the app is back at 100%", (r100 ?? 1) < base * 0.01)
                                                measure([obj]) { back in
                                                    let ratio = (back ?? 0) / base
                                                    check("the app's own sound is untouched again", abs(ratio - 1) < 0.1)
                                                    restore()
                                                    let restored = CA.get(out, kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, as: UInt32.self)
                                                    check("output mute put back as it was", restored == wasMuted)
                                                    log("mixer: done\n")
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private static func fmt(_ v: Double?) -> String { v.map { String(format: "%.4f", $0) } ?? "nil" }

    private static func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }

    private static func waitForAccess(_ m: AppVolumes, tries: Int, _ done: @escaping (Bool) -> Void) {
        m.recheckAccess()
        if m.access == .granted { done(true); return }
        if m.access == .denied || tries <= 0 { done(false); return }
        if tries == 120 { m.requestAccess() }
        after(1) { waitForAccess(m, tries: tries - 1, done) }
    }

    static func processObject(_ pid: pid_t) -> AudioObjectID? {
        var a = CA.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var p = pid
        var obj = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(CA.system, &a, UInt32(MemoryLayout<pid_t>.size), &p, &size, &obj) == noErr,
              obj != kAudioObjectUnknown else { return nil }
        return obj
    }

    final class Meter { var sum = 0.0; var count = 0 }

    /// RMS level of what the given processes play, over 1.5 seconds, through a tap that mutes nothing.
    @available(macOS 14.4, *)
    static func measure(_ objects: [AudioObjectID], _ done: @escaping (Double?) -> Void) {
        let desc = CATapDescription(stereoMixdownOfProcesses: objects)
        desc.uuid = UUID()
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        var tap = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(desc, &tap) == noErr,
              let out = CA.get(CA.system, kAudioHardwarePropertyDefaultOutputDevice, as: AudioObjectID.self),
              let uid = CA.string(out, kAudioDevicePropertyDeviceUID) else { done(nil); return }
        let dict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Brim selftest meter",
            kAudioAggregateDeviceUIDKey: AppVolumes.uidPrefix + "meter." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        var dev = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(dict as CFDictionary, &dev) == noErr else { AudioHardwareDestroyProcessTap(tap); done(nil); return }
        let meter = Meter()
        var proc: AudioDeviceIOProcID?
        let q = DispatchQueue(label: "meter")
        AudioDeviceCreateIOProcIDWithBlock(&proc, dev, q) { _, input, _, output, _ in
            for b in UnsafeMutableAudioBufferListPointer(output) { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
            for b in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                guard let d = b.mData else { continue }
                let n = Int(b.mDataByteSize) / 4
                let p = d.assumingMemoryBound(to: Float.self)
                for i in 0..<n { meter.sum += Double(p[i] * p[i]) }
                meter.count += n
            }
        }
        AudioDeviceStart(dev, proc)
        // Skip the first moment while the device starts.
        after(0.3) { q.sync { meter.sum = 0; meter.count = 0 } }
        after(1.8) {
            AudioDeviceStop(dev, proc)
            if let proc { AudioDeviceDestroyIOProcID(dev, proc) }
            AudioHardwareDestroyAggregateDevice(dev)
            AudioHardwareDestroyProcessTap(tap)
            let r = q.sync { meter.count > 0 ? (meter.sum / Double(meter.count)).squareRoot() : nil }
            done(r)
        }
    }
}
