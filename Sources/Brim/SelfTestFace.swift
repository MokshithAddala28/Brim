import AppKit
import CryptoKit
import SwiftUI

/// Self-test commands for face recognition. They use their own folder and keychain item,
/// never the camera and never the real saved face.
enum SelfTestFace {
    private static var store: FaceModelStore?

    static func run(_ parts: [String], out: URL) -> String {
        func check(_ name: String, _ ok: Bool) -> String { "\(ok ? "PASS" : "FAIL") \(name)\n" }
        func vector(_ seed: UInt64) -> [Float] {
            var s = seed
            return FaceVector.normalised((0..<FaceVector.length).map { _ in
                s = s &* 6364136223846793005 &+ 1442695040888963407
                return Float(Int64(bitPattern: s) >> 40) / Float(1 << 23)
            })!
        }
        let near = FacePlace(x: 600, y: 350, width: 260, yaw: 0, pitch: 0)
        var log = ""
        switch parts.dropFirst().first {
        case "logic":
            // Feeds a decision with 20 frames a second.
            func decide(_ frames: [(open: Double, score: Float?)]) -> [FaceDecision.Verdict] {
                var d = FaceDecision(), t = 0.0
                return frames.map { f in t += 0.05; return d.feed(time: t, openness: f.open, proportion: 1.1, score: f.score, place: near) }
            }
            let open = { (n: Int, s: Float) in Array(repeating: (open: 0.3, score: Optional(s)), count: n) }
            let blink = { (s: Float) in [(open: 0.1, score: Optional(s)), (open: 0.1, score: Optional(s))] }
            log += check("owner with a blink is accepted", decide(open(8, 0.8) + blink(0.8) + open(4, 0.8)).last == .accepted)
            log += check("owner without a blink is never accepted", !decide(open(200, 0.9)).contains(.accepted))
            log += check("stranger who blinks is refused", !decide(open(8, 0.2) + blink(0.2) + open(8, 0.2)).contains(.accepted)
                         && decide(open(8, 0.2)).last == .notYou)
            log += check("just under the limit is refused", !decide(open(8, 0.449) + blink(0.449) + open(8, 0.449)).contains(.accepted))
            log += check("swapping to a stranger after the blink is refused", !decide(open(8, 0.8) + blink(0.8) + open(8, 0.1)).contains(.accepted))
            log += check("stranger blinks, then owner's photo: refused", !decide(open(8, 0.1) + blink(0.1) + open(30, 0.9)).contains(.accepted))
            log += check("eyes shut for long isn't a blink", !decide(open(8, 0.8) + Array(repeating: (open: 0.1, score: Optional(Float(0.8))), count: 30) + open(2, 0.8)).contains(.accepted))
            log += check("malformed vectors score -1", FaceVector.similarity([], []) == -1 && FaceVector.similarity([1], [1, 2]) == -1
                         && FaceVector.similarity([.nan], [1]) == -1 && FaceVector.normalised([Float](repeating: 0, count: 512)) == nil)

            log += check("a blink right at the start counts", decide(open(5, 0.8) + blink(0.8) + open(3, 0.8)).last == .accepted)
            log += check("a low score mid-blink doesn't start over", decide(open(6, 0.8) + blink(0.2) + open(3, 0.8)).last == .accepted)
            // Photo checks: n frames of the owner's face, 30 a second.
            func live(_ n: Int, real: Float?, framed: Bool = false, always: Bool = false, blinkAt: Int? = nil, score: Float = 0.8) -> [FaceDecision.Verdict] {
                var d = FaceDecision(alwaysBlink: always)
                return (1...n).map { i in
                    let shut = blinkAt.map { i >= $0 && i < $0 + 4 } ?? false
                    return d.feed(time: Double(i) / 30, openness: shut ? 0.1 : 0.3, proportion: 1.1, score: score, place: near, real: real, framed: framed)
                }
            }
            log += check("clearly real: accepted without a blink on frame \((live(20, real: 0.97).firstIndex(of: .accepted) ?? -1) + 1)", live(5, real: 0.97).last == .accepted)
            log += check("photo: never accepted", !live(300, real: 0.02).contains(.accepted) && live(20, real: 0.02).last == .fake)
            log += check("video that blinks but looks like a screen: never accepted", !live(300, real: 0.02, blinkAt: 12).contains(.accepted))
            log += check("not sure: asks for a blink, then accepts", live(30, real: 0.6).last == .blink && live(30, real: 0.6, blinkAt: 12).last == .accepted)
            var dip = FaceDecision(alwaysBlink: false)
            log += check("a photo that looks real in most frames: asks for a blink", !(1...300).map { dip.feed(time: Double($0) / 30, openness: 0.3, proportion: 1.1, score: 0.8, place: near, real: $0 % 5 == 2 ? 0.3 : 0.98) }.contains(.accepted))
            log += check("face in a frame: asks for a blink", !live(300, real: 0.97, framed: true).contains(.accepted) && live(30, real: 0.97, framed: true, blinkAt: 12).last == .accepted)
            log += check("no detector: always needs a blink", !live(300, real: nil).contains(.accepted) && live(30, real: nil, blinkAt: 12).last == .accepted)
            log += check("always blink: needs it even if clearly real", !live(300, real: 0.97, always: true).contains(.accepted))
            log += check("real stranger: refused", !live(300, real: 0.99, score: 0.3).contains(.accepted))
            var swap = FaceDecision(alwaysBlink: false)
            for i in 1...8 { _ = swap.feed(time: Double(i) / 30, openness: 0.3, proportion: 1.1, score: 0.1, place: near, real: 0.99) }
            log += check("a real stranger can't vouch for the owner's photo", !(9...200).map { swap.feed(time: Double($0) / 30, openness: 0.3, proportion: 1.1, score: 0.9, place: near, real: 0.05) }.contains(.accepted))
            // A photo on a phone, moved about. `real` is what the detector would say at each moment.
            func photo(_ n: Int, _ f: (Int) -> (open: Double, place: FacePlace, real: Float)) -> [FaceDecision.Verdict] {
                var d = FaceDecision(alwaysBlink: false)
                return (1...n).map { let x = f($0); return d.feed(time: Double($0) / 30, openness: x.open, proportion: 1.1, score: 0.85, place: x.place, real: x.real) }
            }
            func at(_ w: Double, x: Double = 600, pitch: Double = 0) -> FacePlace { FacePlace(x: x, y: 350, width: w, yaw: 0, pitch: pitch) }
            log += check("far away, even if the detector is fooled: not accepted without a blink", !photo(600) { _ in (0.3, at(150), 0.99) }.contains(.accepted))
            log += check("refused close by, then moved away: not accepted", !photo(400) { $0 < 30 ? (0.3, at(260), 0.05) : (0.3, at(260 - Double(min($0 - 30, 140))), 0.99) }.contains(.accepted))
            log += check("refused, then back close within 15 s: not accepted", !photo(400) { $0 < 30 ? (0.3, at(260), 0.05) : (0.3, at(260), 0.99) }.contains(.accepted))
            log += check("far frames can't vouch once it comes closer", photo(64) { (0.3, at($0 <= 60 ? 150 : 260), 0.99) }.contains(.accepted) == false)
            log += check("blur while moving away isn't a blink", !photo(300) { i in (i % 30 < 5 ? 0.12 : 0.3, at(260 - Double(i % 30) * 4), 0.6) }.contains(.accepted))
            log += check("tilting isn't a blink", !photo(300) { i in (i % 30 < 5 ? 0.12 : 0.3, at(260, pitch: i % 30 < 5 ? 0.25 : 0), 0.6) }.contains(.accepted))
            log += check("sliding sideways isn't a blink", !photo(300) { i in (i % 30 < 5 ? 0.12 : 0.3, at(260, x: 600 + Double(i % 30) * 12), 0.6) }.contains(.accepted))
            log += check("blur of 38% without moving isn't a blink", !photo(300) { i in (i % 30 < 5 ? 0.186 : 0.3, at(260), 0.6) }.contains(.accepted))
            log += check("you, further away: a blink is enough", photo(40) { i in ((12..<16).contains(i) ? 0.1 : 0.3, at(150), 0.95) }.last == .accepted)
            // The detector says nothing for a while, then: photo.
            var early = FaceDecision(alwaysBlink: false)
            log += check("a blink can't get ahead of the photo check", !(1...60).map { i in
                early.feed(time: Double(i) / 30, openness: (6..<10).contains(i) ? 0.1 : 0.3, proportion: 1.1, score: 0.85, place: near, real: i < 10 ? nil : 0.02)
            }.contains(.accepted))
            log += check("a real blink with a slightly shaky head counts", photo(60) { i in
                ((20..<24).contains(i) ? 0.1 : 0.3, at(260 + (i % 2 == 0 ? 8 : -6), x: 600 + (i % 3 == 0 ? 10 : -8), pitch: i % 2 == 0 ? 0.07 : -0.05), 0.6)
            }.last == .accepted)
            log += check("tiny face: asked to come closer", photo(40) { _ in (0.3, at(100), 0.99) }.last == .comeCloser)
            var again = FaceDecision(alwaysBlink: false)
            for i in 1...20 { _ = again.feed(time: Double(i) / 30, openness: 0.3, proportion: 1.1, score: 0.85, place: near, real: 0.05) }
            again.reset(alwaysBlink: false)
            log += check("Try Again doesn't forget the photo", !(21...400).map { again.feed(time: Double($0) / 30, openness: 0.3, proportion: 1.1, score: 0.85, place: near, real: 0.99) }.contains(.accepted))
            log += check("after 15 s you're trusted again", (500...530).map { again.feed(time: Double($0) / 30, openness: 0.3, proportion: 1.1, score: 0.85, place: near, real: 0.99) }.contains(.accepted))
            let size = CGSize(width: 1280, height: 720)
            let crops = [CGRect(x: 10, y: 500, width: 200, height: 210), CGRect(x: 400, y: 100, width: 500, height: 520), CGRect(x: 1000, y: 0, width: 279, height: 300)]
                .flatMap { b in [2.7, 4.0].map { LivenessReader.crop(b, scale: $0, in: size) } }
            log += check("crops stay inside the picture", crops.allSatisfy { CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01).contains($0) })
            let f = CGRect(x: 500, y: 200, width: 200, height: 200)
            log += check("a phone around the face counts as a frame, a box beside it doesn't", FaceFinder.frames(CGRect(x: 450, y: 100, width: 300, height: 500), f)
                         && !FaceFinder.frames(CGRect(x: 650, y: 100, width: 300, height: 500), f) && !FaceFinder.frames(CGRect(x: 550, y: 250, width: 80, height: 80), f))

            // Scan: a head moving in a circle, 12 readings a second. `flip` = Vision's angles point the other way.
            func pts(_ yaw: Double, _ pitch: Double, _ flip: Double) -> FacePoints {
                var p = FaceAlignment.template
                p.nose.x += yaw * flip * 30; p.nose.y += pitch * flip * 30
                return p
            }
            func scan(_ seconds: Double, flip: Double = 1, at path: (Double) -> (Double, Double), vector v: (Double) -> [Float]) -> (ScanGuide, Double, [[Bool]]) {
                var g = ScanGuide(), t = 0.0, seen: [[Bool]] = []
                while t < seconds, !g.isDone {
                    t += 1.0 / 12
                    let (y, p) = path(t)
                    _ = g.feed(time: t, points: pts(y, p, flip), sample: .init(yaw: y, pitch: p, vector: v(t)))
                    if seen.last != g.covered { seen.append(g.covered) }
                }
                return (g, t, seen)
            }
            let circle = { (t: Double) -> (Double, Double) in t < 1 ? (0.03, 0.05) : (0.03 + 0.25 * sin((t - 1) * 1.05), 0.05 + 0.13 * cos((t - 1) * 1.05)) }
            let full = scan(60, at: circle) { _ in vector(1) }
            log += check("one circle is enough (\(String(format: "%.1f", full.1)) s, \(full.0.vectors.count) samples)", full.0.isDone && full.1 < 8)
            for flip in [1.0, -1.0] {
                // Turning only so the nose goes left in the mirrored preview must light the left arc (6 of 0...7).
                let left = scan(6, flip: flip, at: { t in t < 1 ? (0, 0) : (0.3 * flip, 0) }) { _ in vector(1) }
                let up = scan(6, flip: flip, at: { t in t < 1 ? (0, 0) : (0, 0.15 * flip) }) { _ in vector(1) }
                log += check("the arc on the right side lights up (\(flip))", left.0.covered.firstIndex(of: true) == 6 && up.0.covered.firstIndex(of: true) == 0)
            }
            let swapped = scan(40, at: circle) { vector($0 < 1 ? 1 : 2) }
            log += check("another face can't join the scan", !swapped.0.isDone && swapped.0.vectors.allSatisfy { FaceVector.similarity($0, vector(1)) > 0.99 })
            let still = scan(60, at: { _ in (0, 0) }) { _ in vector(1) }
            log += check("not moving at all never finishes", !still.0.isDone)
            let little = scan(60, at: { t in t < 1 ? (0, 0) : (0.2 * sin(t), 0) }) { _ in vector(1) }
            log += check("side to side only still finishes (\(String(format: "%.0f", little.1)) s)", little.0.isDone)
        case "unlock":
            // A pretend Mac that records keys. Nothing real is ever pressed in self-tests.
            final class Fake { var typed = "", keys = 0, waited = 0.0, openAfter = Int.max, protectedAfter = 0.0, unprotectedAt = Int.max }
            func run(_ f: Fake, _ password: String, age: Double? = nil, careful: Bool = false) -> PasswordTyper.Outcome {
                PasswordTyper(mac: .init(isLocked: { f.keys < f.openAfter }, isProtected: { f.waited >= f.protectedAfter && f.keys < f.unprotectedAt },
                                         press: { _, _, t in f.keys += 1; f.typed += t ?? ""; return true }, wait: { f.waited += $0 })).type(password, fieldAge: age, careful: careful)
            }
            let ok = Fake()
            log += check("types the whole password, then Return", run(ok, "Té st🔑9") == .typed && ok.typed == "Té st🔑9" && ok.keys == 3 + 7 + 1)
            let early = Fake(); early.openAfter = 0
            log += check("nothing at all if unlocked", run(early, "secret") == .notLocked && early.keys == 0)
            var leaked = false
            for n in 1..<9 { let f = Fake(); f.openAfter = n; if run(f, "secret") == .typed || f.keys > n { leaked = true } }
            log += check("stops at the very key the Mac opens", !leaked)
            let slow = Fake(); slow.protectedAfter = 1.2
            log += check("waits for the password field", run(slow, "secret") == .typed)
            let never = Fake(); never.protectedAfter = 99
            log += check("types nothing without a protected field", run(never, "secret") == .notProtected && never.typed.isEmpty)
            let lost = Fake(); lost.unprotectedAt = 5
            log += check("stops if the protection goes away", run(lost, "secret") == .notProtected && lost.typed == "se")
            log += check("an empty password is never sent", run(Fake(), "") == .failed)
            let cold = Fake(), warm = Fake(), half = Fake(), again = Fake()
            _ = run(cold, "twelve chars"); _ = run(warm, "twelve chars", age: 0.6); _ = run(half, "twelve chars", age: 0.3)
            log += "time to type 12 characters: field not up \(Int(cold.waited * 1000)) ms, up \(Int(warm.waited * 1000)) ms, nearly up \(Int(half.waited * 1000)) ms\n"
            log += check("no pause once the field is up", warm.waited < 0.13 && warm.typed == "twelve chars" && warm.keys == cold.keys - 1)
            log += check("waits only for the rest of it", abs(half.waited - warm.waited - 0.1) < 0.001)
            log += check("slower again after a refused password", run(again, "twelve chars", age: 9, careful: true) == .typed && again.waited > 0.6)
            let opened = Fake(); opened.openAfter = 0
            log += check("nothing if it opened after the field came up", run(opened, "secret", age: 0.5) == .notLocked && opened.keys == 0)
            log += check("notices you typing", FaceUnlock.isSomeoneTyping(lastKey: 0.2, ownKey: nil) && FaceUnlock.isSomeoneTyping(lastKey: 0.1, ownKey: 0.5))
            log += check("but not its own key, or an old one", !FaceUnlock.isSomeoneTyping(lastKey: 0.3, ownKey: 0.3) && !FaceUnlock.isSomeoneTyping(lastKey: 0.31, ownKey: 0.3) && !FaceUnlock.isSomeoneTyping(lastKey: 2, ownKey: nil))
            log += check("the real keyboard is off in tests", PasswordTyper.real() == nil)

            var p = UnlockPolicy(); let t0 = Date()
            log += check("not before you've unlocked yourself", !p.mayUnlock(at: t0))
            p.passwordSaved(at: t0)
            log += check("for 48 hours", p.mayUnlock(at: t0 + 47.9 * 3600) && !p.mayUnlock(at: t0 + 48.1 * 3600))
            p.unlockedByFace()
            log += check("unlocking by face doesn't extend that", !p.mayUnlock(at: t0 + 48.1 * 3600))
            log += check("turning the clock back doesn't either", !p.mayUnlock(at: t0 - 3600))
            p.unlockedByHand(at: t0 + 40 * 3600)
            log += check("unlocking yourself does", p.mayUnlock(at: t0 + 80 * 3600))
            p.passwordRefused()
            log += check("one wrong password is allowed", p.mayUnlock(at: t0 + 41 * 3600))
            p.passwordRefused(); p.unlockedByHand(at: t0 + 41 * 3600)
            log += check("two stop it, even after unlocking yourself", !p.mayUnlock(at: t0 + 41 * 3600))
            p.passwordSaved(at: t0 + 42 * 3600)
            log += check("until a new password is saved", p.mayUnlock(at: t0 + 42 * 3600))

            do {
                try Secret.password.store(Data("not a real password".utf8))
                log += check("password is kept in the keychain", try Secret.password.read(interactive: false) == Data("not a real password".utf8))
                FaceUnlock.shared.debugShow(.unlock)
                FaceUnlock.shared.setMode(.practice)
                log += check("switching to practice deletes it", !Secret.password.exists)
                try Secret.password.store(Data("x".utf8))
                FaceUnlock.shared.debugShow(.unlock)
                FaceUnlock.shared.setMode(.off)
                log += check("switching off deletes it", !Secret.password.exists)
                FaceUnlock.shared.setMode(.unlock)
                log += check("can't be switched on without a password", FaceUnlock.shared.mode == .off)
            } catch { log += "FAIL keychain: \(error)\n" }

        case "practice":
            // When it looks.
            var g = LookGate()
            g.locked(at: 100, displayOn: true)
            log += check("not right after locking by hand", !g.shouldLook(now: 103, lastInput: 102.9))
            log += check("not without a touch", !g.shouldLook(now: 130, lastInput: 102.9))
            log += check("after a touch, once", g.shouldLook(now: 140, lastInput: 139.9) && !g.shouldLook(now: 141, lastInput: 139.9))
            g.ended(at: 145, .nobody)
            log += check("not again at once", !g.shouldLook(now: 146, lastInput: 145.9) && g.shouldLook(now: 148, lastInput: 147.9))
            g.displaySlept()
            log += check("never while the display is off", !g.shouldLook(now: 200, lastInput: 199.9))
            g.displayWoke()
            log += check("when the display wakes", g.shouldLook(now: 201, lastInput: 100))
            var asleep = LookGate()
            asleep.locked(at: 100, displayOn: false); asleep.displayWoke()
            log += check("when the display slept before locking", asleep.shouldLook(now: 101, lastInput: 50))
            for i in 0..<5 { g.ended(at: 210 + Double(i) * 10, i % 2 == 0 ? .stranger : .photo) }
            log += check("stops after 5 refusals", g.hasGivenUp && !g.shouldLook(now: 400, lastInput: 399))
            g.displaySlept(); g.displayWoke()
            log += check("waking the display doesn't reset that", !g.shouldLook(now: 500, lastInput: 499))
            g.unlocked(); g.locked(at: 600, displayOn: true)
            log += check("unlocking does", g.shouldLook(now: 610, lastInput: 609))
            g.ended(at: 612, .recognised)
            log += check("stops once recognised", !g.shouldLook(now: 700, lastInput: 699))
            var none = LookGate()
            log += check("never while unlocked", !none.shouldLook(now: 50, lastInput: 49))

            // What it concludes.
            func result(_ v: (Double) -> FaceDecision.Verdict) -> (FaceUnlock.Outcome?, Double) {
                var r = LookResult(start: 0), t = 0.0
                while t < 60 { t += 1.0 / 30; if let o = r.feed(v(t), at: t) { return (o, t) } }
                return (nil, t)
            }
            log += check("recognised at once", result { $0 < 1 ? .blink : .accepted }.0 == .recognised)
            log += check("stranger after 1.5 s", result { _ in .notYou }.0 == .stranger && result { _ in .notYou }.1 < 1.7)
            log += check("photo after 1.5 s", result { _ in .fake }.0 == .photo)
            log += check("one bad moment isn't a refusal", result { $0.truncatingRemainder(dividingBy: 2) < 1 ? .notYou : .checking }.0 == .unsure)
            log += check("camera goes off after 20 s", result { _ in .noFace }.0 == .nobody && result { _ in .noFace }.1 < 20.1 && result { _ in .blink }.0 == .unsure)

            var calm = LookGate(); calm.locked(at: 0, displayOn: true)
            log += check("no blink needed at first", !calm.needsBlink(always: false) && calm.needsBlink(always: true))
            calm.ended(at: 1, .nobody); calm.ended(at: 2, .unsure)
            log += check("nor after nobody was there", !calm.needsBlink(always: false))
            calm.ended(at: 3, .photo)
            log += check("but after a photo was refused", calm.needsBlink(always: false))
            calm.unlocked(); calm.locked(at: 9, displayOn: true)
            log += check("until the next lock", !calm.needsBlink(always: false))

            // Whole chain: camera results in, verdict out.
            var mine = [Float](repeating: 0, count: 512); mine[0] = 1
            let p = FaceProfile(modelID: FaceModelStore.id, created: Date(), vectors: [mine])
            func out(_ t: Double, open: Double = 0.3, face: Bool = true, real: Float? = 0.99, size: Double = 300) -> FaceCamera.Output {
                let f = SeenFace(points: FaceAlignment.template, widthInPixels: size, eyeOpenness: open, yaw: 0, pitch: 0, count: 1, box: CGRect(x: 400, y: 200, width: size, height: size))
                return .init(time: t, face: face ? f : nil, vector: face ? mine : nil, real: face ? real : nil)
            }
            func verdicts(_ real: Float?, _ size: Double = 300) -> [FaceDecision.Verdict] {
                var k = FaceJudge(alwaysBlink: false)
                return (1...300).map { k.feed(out(Double($0) / 30, real: real, size: size), profile: p) }
            }
            log += check("clearly real: no blink", (verdicts(0.99).firstIndex(of: .accepted) ?? 99) < 10)
            log += check("not sure: asks for a blink", !verdicts(0.7).contains(.accepted) && verdicts(0.7).last == .blink)
            log += check("no photo check: asks for a blink", !verdicts(nil).contains(.accepted) && verdicts(nil).last == .blink)
            log += check("far away: asks for a blink", !verdicts(0.99, 150).contains(.accepted) && verdicts(0.99, 150).last == .blink)
            log += check("a photo: refused", !verdicts(0.1).contains(.accepted) && verdicts(0.1).last == .fake)
            var j = FaceJudge(alwaysBlink: true)
            log += check("always on: no blink, no unlock", !(1...300).map { j.feed(out(Double($0) / 30), profile: p) }.contains(.accepted))
            j.reset()
            log += check("with a blink", (1...40).map { j.feed(out(20 + Double($0) / 30, open: (12..<16).contains($0) ? 0.1 : 0.3), profile: p) }.contains(.accepted))
            log += check("an empty picture starts over", j.feed(out(30, face: false), profile: p) == .noFace)
            log += check("this Mac can draw on the lock screen", LockNotch.shared.canShow && LockNotch.shared.debugCheck())
            film(LockNotch()) { c, _ in
                let l = c.debugLock, n = l.notch
                var times: [(before: TimeInterval, after: TimeInterval)] = []
                func sizes(_ m: LockNotch.Message?) -> [CGRect] {
                    l.debugStep(m)
                    return (0..<50).map { _ in
                        RunLoop.current.run(until: Date().addingTimeInterval(0.016))
                        let before = ProcessInfo.processInfo.systemUptime, shape = c.debugShape
                        times.append((before, ProcessInfo.processInfo.systemUptime))
                        return shape
                    }
                }
                // A layout pass at the worst moment must not make it jump open.
                l.debugStep(.looking)
                c.needsLayout = true; c.layoutSubtreeIfNeeded()
                let opening = sizes(.looking), change = sizes(.typeIt), closing = sizes(nil)
                let all = opening + change + closing
                log += check("the lock notch never leaves the top edge", all.allSatisfy { abs($0.maxY - 120) < 0.01 })
                log += check("it covers the real notch while open", opening.last!.width > n.width + 20 && opening.last!.height > n.height + 40)
                log += check("it closes to just inside the real notch", closing.last!.width <= n.width && closing.last!.height <= n.height)
                // Per frame of 1/60 s, so a busy Mac that skips a few, or stops right while measuring, isn't taken for a jump.
                let steps: [CGFloat] = (1..<all.count).map { i in
                    let frames = max(1, (times[i].after - times[i - 1].before) * 60)
                    return abs(all[i].height - all[i - 1].height) / CGFloat(frames)
                }
                log += check("no frame jumps (largest step \(Int(steps.max()!)) pt)", steps.max()! < 16)
                log += check("no wobble when it closes", !zip(closing.dropFirst(), closing.dropFirst(2)).contains { $1.height > $0.height + 0.05 })
            }
            LockNotch.shared.show(.looking)
            log += check("nothing is shown while unlocked", LockNotch.shared.message == nil)
            log += check("off by default", FaceUnlock.shared.mode == .off)
        case "store":
            FaceStore.delete()
            let p = FaceProfile(modelID: FaceModelStore.id, created: Date(timeIntervalSince1970: 1000), vectors: [vector(1), vector(2)])
            do {
                try FaceStore.save(p)
                log += check("face can be saved and opened", try FaceStore.load(interactive: false) == p)
                let first = try Data(contentsOf: FaceStore.url)
                let mode = (try FileManager.default.attributesOfItem(atPath: FaceStore.url.path)[.posixPermissions] as? Int) ?? 0
                log += check("file is private to this user", mode == 0o600)
                log += check("file isn't readable text", !String(decoding: first, as: UTF8.self).contains("vectors"))
                var bad = first; bad[bad.count / 2] ^= 1
                try bad.write(to: FaceStore.url)
                log += check("a changed file is refused", (try? FaceStore.load(interactive: false)) == nil)
                try FaceStore.save(p)
                try first.write(to: FaceStore.url)
                log += check("an old copy put back is refused", (try? FaceStore.load(interactive: false)) == nil)
                var other = p; other.modelID = "another"
                try FaceStore.save(other)
                log += check("another model's data is refused", (try? FaceStore.load(interactive: false)) == nil)
                FaceStore.delete()
                log += check("delete removes the file and the key", try FaceKey.read(interactive: false) == nil && !FaceStore.exists)
            } catch { log += "FAIL store threw \(error)\n" }
        case "keysave":
            do { try FaceStore.save(FaceProfile(modelID: FaceModelStore.id, created: Date(), vectors: [vector(1)])); try Secret.password.store(Data("pretend".utf8)); log += "saved\n" } catch { log += "FAIL \(error)\n" }
        case "keyload":
            do { log += check("another build can open the saved face silently", try FaceStore.load(interactive: false) != nil && Secret.password.read(interactive: false) == Data("pretend".utf8)) }
            catch { log += "NOTE another build can't open it silently: \(error)\n" }
        case "takeover":
            // Run by another build than the one that saved: first refused, then made its own.
            log += check("not readable for another build", Secret.faceKey.exists && !Secret.faceKey.isReadable && Secret.password.exists && !Secret.password.isReadable)
            FaceSetup.shared.refresh()
            log += check("Brim notices that, and isn't ready", FaceSetup.shared.needsPermission && !FaceSetup.shared.isReadyForLock)
            do {
                // What claim() does once macOS has handed the data over.
                try Secret.password.store(Data("pretend".utf8))
                log += check("saved again, it reads silently", Secret.password.isReadable)
                try Secret.password.claim()
                log += check("claiming what's already its own changes nothing", try Secret.password.read(interactive: false) == Data("pretend".utf8))
            } catch { log += "FAIL \(error)\n" }
        case "silent":
            log += check("still readable after a restart", (1...5).allSatisfy { _ in Secret.password.isReadable })
        case "handover":
            // handover <app>: give the key to another copy of Brim.
            log += "handover worked: \(FaceHandover.give(FaceHandover.collect(), to: URL(fileURLWithPath: parts.dropFirst(2).joined(separator: " "))))\n"
        case "cleanup":
            FaceStore.delete(); Secret.password.delete(); try? FileManager.default.removeItem(at: FaceModelStore.folder)
        case "model":
            // model <zip> : install from a local copy, then damage it.
            try? FileManager.default.removeItem(at: FaceModelStore.modelURL) // start clean
            let zip = URL(fileURLWithPath: parts.dropFirst(2).joined(separator: " "))
            let broken = out.appendingPathComponent("broken.zip")
            if var d = try? Data(contentsOf: zip) { d[d.count / 2] ^= 1; try? d.write(to: broken) }
            log += check("a damaged download is refused", FaceModelStore.install(zip: broken) != nil && !FileManager.default.fileExists(atPath: FaceModelStore.modelURL.path))
            try? FileManager.default.removeItem(at: broken)
            let problem = FaceModelStore.install(zip: zip)
            log += check("the real one installs \(problem ?? "")", problem == nil && FaceModelStore.isIntact)
        // The real download, as the button does it. Use "wait" between these: updates arrive on the main thread.
        case "download":
            if store == nil { try? FileManager.default.removeItem(at: FaceModelStore.modelURL); store = FaceModelStore() }
            store?.download()
        case "canceldownload": store?.cancel()
        case "removemodel": store?.remove()
        case "downloadstate":
            log += "download: \(store.map { String(describing: $0.state) } ?? "-") intact=\(FaceModelStore.isIntact)\n"
        case "engine":
            do {
                let t0 = Date()
                let intact = FaceModelStore.isIntact
                let t1 = Date()
                let reader = try FaceReader(modelURL: FaceModelStore.modelURL)
                let t2 = Date()
                let a = picture(seed: 1), b = picture(seed: 2)
                var pts = FaceAlignment.template
                pts = FacePoints(leftEye: at(pts.leftEye), rightEye: at(pts.rightEye), nose: at(pts.nose), mouthLeft: at(pts.mouthLeft), mouthRight: at(pts.mouthRight))
                let va = try reader.read(a, pts), va2 = try reader.read(a, pts), vb = try reader.read(b, pts)
                let t3 = Date()
                for _ in 0..<20 { _ = try reader.read(a, pts) }
                log += String(format: "timing: hash %.2fs, load %.2fs, one face %.1fms\n", t1.timeIntervalSince(t0), t2.timeIntervalSince(t1), Date().timeIntervalSince(t3) * 50)
                log += check("model is intact and gives 512 numbers", intact && va.count == 512)
                log += check("same picture, same result", FaceVector.similarity(va, va2) > 0.999)
                log += "different patterns score \(FaceVector.similarity(va, vb))\n"
                let t = FaceAlignment.transform(from: pts)!
                let eye = pts.leftEye.applying(t)
                log += check("faces are lined up correctly", hypot(eye.x - FaceAlignment.template.leftEye.x, eye.y - FaceAlignment.template.leftEye.y) < 0.01)
            } catch { log += "FAIL engine: \(error)\n" }
        case "look":
            // look <image>...: run the whole pipeline on pictures, compare each with the first.
            var first: [Float]?
            for path in parts.dropFirst(2) {
                guard let image = NSImage(contentsOfFile: path), let buffer = pixels(image) else { log += "can't open \(path)\n"; continue }
                do {
                    let o = try FaceSetup.shared.camera.debugLook(at: buffer)
                    if let f = o.face {
                        let s = o.vector.flatMap { v in first.map { FaceVector.similarity($0, v) } }
                        if first == nil { first = o.vector }
                        if let l = LivenessReader() {
                            log += "  real at box scale: " + [0.9, 1.0, 1.06, 1.12, 1.18, 1.25, 1.4].map { k in "\(k)=\(String(format: "%.2f", l.real(buffer, f.box, boxScale: k) ?? -1))" }.joined(separator: " ") + "\n"
                            let t = Date(); for _ in 0..<50 { _ = l.real(buffer, f.box) }
                            log += String(format: "  one check %.1f ms", Date().timeIntervalSince(t) * 20)
                            let u = Date(); for _ in 0..<50 { _ = try FaceSetup.shared.camera.debugLook(at: buffer) }
                            log += String(format: ", whole frame %.1f ms\n", Date().timeIntervalSince(u) * 20)
                        }
                        log += "\((path as NSString).lastPathComponent): face width=\(Int(f.widthInPixels)) yaw=\(String(format: "%.2f", f.yaw)) pitch=\(String(format: "%.2f", f.pitch)) eyes=\(String(format: "%.2f", f.eyeOpenness)) count=\(f.count) real=\(o.real.map { String(format: "%.2f", $0) } ?? "-") framed=\(o.framed) vs first=\(s.map { String(format: "%.3f", $0) } ?? "-")\n"
                    } else { log += "\((path as NSString).lastPathComponent): no face\n" }
                } catch { log += "look error: \(error.localizedDescription)\n" }
            }
        case "windows": snapshots(out)
        default: log += "unknown face command\n"
        }
        return log
    }

    private static func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * 3 + 200, y: p.y * 3 + 100) }

    private static func buffer(_ w: Int, _ h: Int, draw: (CGContext) -> Void) -> CVPixelBuffer? {
        var b: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &b)
        guard let b else { return nil }
        CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
        guard let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b),
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        draw(c)
        return b
    }

    private static func pixels(_ image: NSImage) -> CVPixelBuffer? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return buffer(cg.width, cg.height) { c in
            c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            c.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        }
    }

    private static func picture(seed: Int) -> CVPixelBuffer {
        buffer(800, 600) { c in
            for i in 0..<400 {
                let v = (i * 7919 * seed) % 997
                c.setFillColor(red: CGFloat(v % 10) / 10, green: CGFloat(v % 7) / 7, blue: CGFloat(v % 13) / 13, alpha: 1)
                c.fill(CGRect(x: (v * 31) % 800, y: (v * 17 + i) % 600, width: 60, height: 45))
            }
        }!
    }

    /// Draws the window in its different states, off-screen.
    private static func snapshots(_ out: URL) {
        let face = FaceSetup.shared
        func snap(_ name: String) {
            let host = NSHostingView(rootView: FaceSetupView().background(Color(nsColor: .windowBackgroundColor)))
            host.frame.size = host.fittingSize
            let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
            w.contentView = host
            w.orderBack(nil)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("face-\(name).png"))
            }
            w.orderOut(nil)
        }
        func see(_ t: Double, yaw: Double = 0, pitch: Double = 0, open: Double = 0.3, real: Float? = nil, vector: [Float]?) {
            let f = SeenFace(points: FaceAlignment.template, widthInPixels: 300, eyeOpenness: open, yaw: yaw, pitch: pitch, count: 1, box: CGRect(x: 400, y: 200, width: 300, height: 300))
            face.feed(.init(time: t, face: f, vector: vector, real: real))
        }
        var mine = [Float](repeating: 0, count: 512); mine[0] = 1
        var other = [Float](repeating: 0, count: 512); other[1] = 1
        snap("idle")
        face.debugStart(.idle, profile: FaceProfile(modelID: FaceModelStore.id, created: Date(), vectors: [mine]))
        face.test()
        SelfTest.note("camera with the window closed: \(face.mode == .idle ? "stays off" : "FAIL, started")")
        face.debugStart(.learning)
        for i in 0..<5 { see(Double(i) * 0.25 + 1, vector: mine) }
        for i in 0..<6 { see(Double(i) * 0.25 + 3, yaw: 0.3, pitch: i > 2 ? 0.15 : 0, vector: mine) }
        snap("learning")
        let p = FaceProfile(modelID: FaceModelStore.id, created: Date(), vectors: [mine])
        face.debugStart(.testing, profile: p)
        for i in 0..<8 { see(Double(i) * 0.05 + 1, vector: other) }
        snap("stranger")
        face.debugStart(.testing, profile: p)
        for i in 0..<8 { see(Double(i) * 0.05 + 10, vector: mine) }
        snap("blink")
        see(10.5, open: 0.1, vector: mine); see(10.55, open: 0.1, vector: mine)
        for i in 0..<4 { see(Double(i) * 0.05 + 10.6, vector: mine) }
        snap("accepted")
        face.debugStart(.testing, profile: p)
        for i in 0..<12 { see(Double(i) * 0.05 + 20, real: 0.03, vector: mine) }
        snap("photo")
        face.stop()
        // The lock screen notch, one picture per message, and the window with results.
        let messages: [LockNotch.Message] = [.looking, .blink, .closer, .unlocking, .outcome(.photo, practice: false), .outcome(.stranger, practice: false), .typeIt, .newPassword, .notReady, .outcome(.recognised, practice: true), .outcome(.photo, practice: true), .gaveUp(practice: true)]
        for (i, m) in messages.enumerated() {
            let l = LockNotch()
            l.debugSet(m)
            film(l) { c, _ in
                RunLoop.current.run(until: Date().addingTimeInterval(0.8))
                write(c.debugImage(), "locknotch-\(i)", out)
            }
        }
        for (o, s, m, r) in [(FaceUnlock.Outcome.nobody, 20.0, nil, nil), (.photo, 2.3, 81, 4), (.stranger, 1.9, 12, 97), (.recognised, 1.4, 78, 99)] as [(FaceUnlock.Outcome, Double, Int?, Int?)] {
            FaceUnlock.shared.add(.init(date: Date(), outcome: o, seconds: s, match: m, real: r))
        }
        face.debugReady()
        snap("practice")
        FaceUnlock.shared.debugShow(.unlock)
        snap("unlock")
        FaceUnlock.shared.debugShow(.off)
        let e = PasswordEntry(); e.debugFail()
        render(PasswordSheet(entry: e).background(Color(nsColor: .windowBackgroundColor)), "passwordsheet", out)
        // The notch while it moves, to see that it grows, changes and shrinks smoothly.
        let moving = LockNotch()
        film(moving) { c, _ in
            func shoot(_ name: String, _ m: LockNotch.Message?, _ frames: Int, _ pause: Double = 0.03) {
                moving.debugStep(m)
                for i in 0..<frames {
                    RunLoop.current.run(until: Date().addingTimeInterval(pause))
                    write(c.debugImage(), "move-\(name)-\(i)", out)
                }
            }
            shoot("1open", .looking, 24)
            shoot("2blink", .blink, 4)
            shoot("2look", .looking, 16)
            shoot("3unlock", .unlocking, 60, 0.01)
            shoot("4shake", .outcome(.stranger, practice: false), 14)
            shoot("5close", nil, 16)
        }
    }

    /// Runs `body` with the lock-screen notch in a window off screen.
    private static func film(_ lock: LockNotch, _ body: (LockNotchCanvas, NSWindow) -> Void) {
        let c = LockNotchCanvas(lock: lock)
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 520, height: 120), styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView = c
        w.orderBack(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        body(c, w)
        w.orderOut(nil)
    }

    private static func write(_ image: CGImage?, _ name: String, _ out: URL) {
        guard let image else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name).png"))
    }

    private static func render<V: View>(_ view: V, _ name: String, _ out: URL) {
        let host = NSHostingView(rootView: view)
        host.frame.size = host.fittingSize
        let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView = host
        w.orderBack(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name).png"))
        }
        w.orderOut(nil)
    }
}
