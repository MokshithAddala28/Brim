import SwiftUI

/// The line along the notch's brim that fills up: volume, brightness, battery.
struct BrimLine: View {
    var level: Double
    var tint: Color = .white
    /// Fills up from nothing when it appears.
    var sweeps = false
    @StateObject private var arrival = Arrival()

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(tint).frame(width: sweeps && !arrival.here ? 0 : max(0, min(1, level)) * g.size.width)
                    .animation(Motion.calm ? nil : .spring(response: 0.26, dampingFraction: 0.74), value: level)
                    .animation(Motion.fill.delay(0.12), value: arrival.here)
            }
        }
        .frame(height: 3.5)
        .onAppear { arrival.now() }
        .accessibilityHidden(true)
    }
}

/// What hangs under the closed island's row, if anything: a pop-up's words and line, the charge, or the line being sung.
struct NotchLip: View {
    @ObservedObject var vm: NotchViewModel

    var body: some View {
        // Clear of the round corners.
        let inset = max(14, min(vm.collapsedBottomRadius, 18))
        Group {
            if let p = vm.popup {
                VStack(spacing: 4) {
                    if let t = p.title { Text(t).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).truncationMode(.middle).frame(height: 14) }
                    if let l = p.level { BrimLine(level: l, tint: p.tint, sweeps: p.kind != .volume && p.kind != .brightness) }
                }
            } else if vm.activity == .charging {
                BrimLine(level: Double(vm.battery.percent ?? 0) / 100, tint: .green, sweeps: true)
            } else if vm.lyricsUnderNotch {
                LyricCaption(vm: vm, store: vm.lyrics)
            }
        }
        .padding(.horizontal, inset)
        .frame(height: vm.lipHeight, alignment: .top)
        .transition(.melt(scale: 0.8, blur: 5, shift: CGSize(width: 0, height: -10), anchor: .top))
    }
}
