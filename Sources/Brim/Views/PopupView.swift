import SwiftUI

extension Color {
    static let sunlight = Color(red: 1, green: 0.8, blue: 0.25)
}

/// The line along the notch's brim that fills up: volume, brightness, battery. It glows in its own colour.
struct BrimLine: View {
    var level: Double
    var tint: Color = .white
    /// Fills up from nothing when it appears.
    var sweeps = false
    /// Gives a little every time this changes: pressed on at the very end.
    var bumps = 0
    @StateObject private var arrival = Arrival()

    static let height: CGFloat = 6

    var body: some View {
        GeometryReader { g in
            let full = max(0, min(1, level)) * g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.16))
                // Never thinner than it's high, or its round ends would be squashed.
                Capsule().fill(LinearGradient(colors: [tint.opacity(0.6), tint], startPoint: .leading, endPoint: .trailing))
                    .frame(width: sweeps && !arrival.here ? 0 : level < 0.005 ? 0 : max(Self.height, full))
                    .shadow(color: tint.opacity(0.55), radius: 4)
                    .animation(Motion.calm ? nil : .spring(response: 0.26, dampingFraction: 0.74), value: level)
                    .animation(Motion.fill.delay(0.12), value: arrival.here)
            }
        }
        .frame(height: Self.height)
        .pops(on: bumps, by: 0.035)
        .onAppear { arrival.now() }
        .accessibilityHidden(true)
    }
}

/// The speaker, whose waves light up one by one, or a sun that turns and grows as it gets brighter.
struct LevelIcon: View {
    var popup: Popups.Popup
    var bumps = 0

    var body: some View {
        let isSun = popup.kind == .brightness, level = popup.level ?? 1
        Sym(name: popup.symbol, size: 13, color: isSun ? .sunlight : .white.opacity(popup.text == "Muted" ? 0.8 : 1), lit: popup.lit)
            .rotationEffect(.degrees(isSun ? level * 135 : 0))
            .scaleEffect(isSun ? 0.78 + 0.3 * level : 1)
            .animation(Motion.snap, value: popup)
            .pops(on: popup.symbol)
            .pops(on: bumps)
    }
}

/// The same in the open notch, where the brim is out of the way.
struct LevelPill: View {
    var popup: Popups.Popup
    var bumps: Int

    var body: some View {
        HStack(spacing: 10) {
            LevelIcon(popup: popup, bumps: bumps).frame(width: 20)
            BrimLine(level: popup.level ?? 0, tint: popup.tint, bumps: bumps).frame(width: 130)
            RollingText(text: popup.text, size: 12).fixedSize().frame(width: 40, alignment: .trailing)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color(white: 0.13), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.5), radius: 10, y: 3)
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
                    if let l = p.level { BrimLine(level: l, tint: p.tint, sweeps: !p.isLevel, bumps: vm.popups.bumps) }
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
