import SwiftUI

/// The line along the notch's brim that fills up: volume, brightness, battery.
struct BrimLine: View {
    var level: Double
    var tint: Color = .white

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(tint).frame(width: max(0, min(1, level)) * g.size.width)
                    .animation(.spring(response: 0.25, dampingFraction: 0.85), value: level)
            }
        }
        .frame(height: 3)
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
                    if let l = p.level { BrimLine(level: l, tint: p.tint) }
                }
            } else if vm.activity == .charging {
                BrimLine(level: Double(vm.battery.percent ?? 0) / 100, tint: .green)
            } else if vm.lyricsUnderNotch {
                LyricCaption(vm: vm, store: vm.lyrics)
            }
        }
        .padding(.horizontal, inset)
        .frame(height: vm.lipHeight, alignment: .top)
        .transition(.opacity)
    }
}
