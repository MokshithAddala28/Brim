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
            guard let obj = processObject(pid) else {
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
                    let brim = processObject(getpid()) ?? kAudioObjectUnknown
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
                                                log("mixer: Brim's own output at 100% \(fmt(r100))\n")
                                                // Once Brim plays nothing, macOS drops its audio process entry, so there may be nothing to measure.
                                                let gone = r100 == nil && processObject(getpid()) == nil
                                                check("Brim plays nothing once the app is back at 100%", gone || (r100 ?? 1) < base * 0.01)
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

    /// `render`: the playback code fed made-up buffers. Needs no permission and no sound.
    static func renderTest() -> String {
        guard #available(macOS 14.4, *) else { return "render: needs macOS 14.4\n" }
        var log = ""
        func check(_ name: String, _ ok: Bool) { log += "\(ok ? "PASS" : "FAIL") render: \(name)\n" }
        let frames = 64, L: Float = 0.8, R: Float = -0.4, mic: Float = 0.9

        /// Buffers with the given channel counts, each sample set by `fill(buffer, channel, frame)`.
        func list(_ channels: [Int], fill: (Int, Int, Int) -> Float) -> UnsafeMutableAudioBufferListPointer {
            let l = AudioBufferList.allocate(maximumBuffers: max(1, channels.count)) // 0 isn't allowed
            l.count = channels.count
            for (i, ch) in channels.enumerated() {
                let p = UnsafeMutablePointer<Float>.allocate(capacity: frames * ch)
                for f in 0..<frames { for c in 0..<ch { p[f * ch + c] = fill(i, c, f) } }
                l[i] = AudioBuffer(mNumberChannels: UInt32(ch), mDataByteSize: UInt32(frames * ch * 4), mData: p)
            }
            return l
        }
        func free(_ l: UnsafeMutableAudioBufferListPointer) {
            for b in l { b.mData?.deallocate() }
            l.unsafeMutablePointer.deallocate()
        }
        /// Output sample: buffer, channel, frame.
        func sample(_ l: UnsafeMutableAudioBufferListPointer, _ b: Int, _ c: Int, _ f: Int) -> Float {
            l[b].mData!.assumingMemoryBound(to: Float.self)[f * Int(l[b].mNumberChannels) + c]
        }
        func near(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 0.0001 }
        let stereoApp: (Int, Int, Int) -> Float = { _, c, _ in c == 0 ? L : R }
        /// Runs render at a fixed level and returns the output.
        func run(_ inCh: [Int], _ outCh: [Int], gain: Float, fill: @escaping (Int, Int, Int) -> Float) -> UnsafeMutableAudioBufferListPointer {
            let i = list(inCh, fill: fill)
            let o = list(outCh) { _, _, _ in 9 } // garbage that must be cleared
            VolumeTap.render(i.unsafePointer, o.unsafeMutablePointer, GainBox(gain))
            free(i)
            return o
        }

        // 1. The usual case: one interleaved stereo buffer in, stereo out, at 25%.
        var o = run([2], [2], gain: 0.25, fill: stereoApp)
        check("stereo at 25%", (0..<frames).allSatisfy { near(sample(o, 0, 0, $0), L * 0.25) && near(sample(o, 0, 1, $0), R * 0.25) })
        free(o)

        // 2. The output device has its own microphone: its buffer comes first and must be ignored.
        o = run([1, 2], [2], gain: 0.25) { b, c, _ in b == 0 ? mic : (c == 0 ? L : R) }
        check("the microphone before the app is ignored", near(sample(o, 0, 0, 5), L * 0.25) && near(sample(o, 0, 1, 5), R * 0.25))
        free(o)

        // 3. A mono output gets left and right mixed.
        o = run([2], [1], gain: 0.25, fill: stereoApp)
        check("mono output mixes both sides", near(sample(o, 0, 0, 10), (L + R) / 2 * 0.25))
        free(o)

        // 4. A 4-channel output: the app goes to the first two, the rest stay silent.
        o = run([2], [4], gain: 0.5, fill: stereoApp)
        check("4 channels: first two carry the app, the rest are silent",
              near(sample(o, 0, 0, 3), L * 0.5) && near(sample(o, 0, 1, 3), R * 0.5) && sample(o, 0, 2, 3) == 0 && sample(o, 0, 3, 3) == 0)
        free(o)

        // 5. An output with one buffer per channel.
        o = run([2], [1, 1], gain: 0.5, fill: stereoApp)
        check("one buffer per output channel", near(sample(o, 0, 0, 7), L * 0.5) && near(sample(o, 1, 0, 7), R * 0.5))
        free(o)

        // 6. No input at all: silence, never the old buffer contents.
        o = run([], [2], gain: 1, fill: stereoApp)
        check("no input gives silence", (0..<frames).allSatisfy { sample(o, 0, 0, $0) == 0 && sample(o, 0, 1, $0) == 0 })
        free(o)

        // 7. Changing the level glides across one buffer, then holds.
        let box = GainBox(1)
        box.target = 0.5
        let i = list([2], fill: stereoApp)
        o = list([2]) { _, _, _ in 0 }
        VolumeTap.render(i.unsafePointer, o.unsafeMutablePointer, box)
        let first = sample(o, 0, 0, 0), last = sample(o, 0, 0, frames - 1)
        check("a change starts at the old level and ends near the new one", near(first, L) && last < L * 0.52 && last > L * 0.5)
        VolumeTap.render(i.unsafePointer, o.unsafeMutablePointer, box)
        check("then holds the new level", near(sample(o, 0, 0, 0), L * 0.5) && near(sample(o, 0, 0, frames - 1), L * 0.5))
        free(i); free(o)
        return log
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
            // Only the last input is the sound being measured (see VolumeTap.render).
            if let b = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)).last {
                guard let d = b.mData else { return }
                let n = Int(b.mDataByteSize) / 4
                let p = d.assumingMemoryBound(to: Float.self)
                for i in 0..<n { meter.sum += Double(p[i] * p[i]) }
                meter.count += n
            }
        }
        guard VolumeTap.useOnlyLastInput(dev, proc) else {
            if let proc { AudioDeviceDestroyIOProcID(dev, proc) }
            AudioHardwareDestroyAggregateDevice(dev); AudioHardwareDestroyProcessTap(tap); done(nil); return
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
