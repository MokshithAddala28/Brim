import SwiftUI
import UniformTypeIdentifiers

/// Shown while something is dragged up to the notch: pick where it goes.
struct DropZonesView: View {
    @ObservedObject var vm: NotchViewModel
    /// `.item`, `.content` and `.data` between them cover everything that can be dragged.
    static let types: [UTType] = [.fileURL, .url, .image, .text, .item, .content, .data]

    var body: some View {
        HStack(spacing: 10) {
            ForEach(DropZone.allCases) { zone in
                ZoneCard(zone: zone, active: vm.hoveredZone == zone)
                    .onDrop(of: Self.types, isTargeted: Binding(
                        get: { vm.hoveredZone == zone },
                        set: { inside in
                            if inside { vm.hoveredZone = zone } else if vm.hoveredZone == zone { vm.hoveredZone = nil }
                        })) { providers in
                        vm.handleDrop(providers, zone: zone)
                    }
            }
        }
    }
}

private struct ZoneCard: View {
    let zone: DropZone
    let active: Bool

    private var tint: Color {
        switch zone {
        case .airdrop: return .blue
        case .convert: return .purple
        case .shelf: return .orange
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().fill(tint.opacity(active ? 1 : 0.22)).frame(width: 40, height: 40)
                Sym(name: zone.symbol, size: 17, color: active ? .white : tint)
            }
            .scaleEffect(active ? 1.18 : 1)
            Text(zone.title).font(.system(size: 12, weight: .semibold))
            Text(zone.subtitle).font(.system(size: 10.5)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 8).foregroundColor(.white.opacity(0.55))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(tint.opacity(active ? 0.22 : 0.07), in: RoundedRectangle(cornerRadius: NotchViewModel.innerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: NotchViewModel.innerRadius, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: active ? [] : [6, 5]))
                .foregroundColor(tint.opacity(active ? 0.9 : 0.4))
        )
        .scaleEffect(active ? 1.03 : 1)
        .animation(Motion.snap, value: active)
    }
}
