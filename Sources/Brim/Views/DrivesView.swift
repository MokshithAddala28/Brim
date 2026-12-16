import SwiftUI

/// The Drives tab: everything you can eject. Only shown while something is plugged in.
struct DrivesView: View {
    @ObservedObject var drives: Drives
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !compact {
                HStack {
                    SectionLabel(text: drives.drives.count == 1 ? "1 drive" : "\(drives.drives.count) drives")
                    Spacer()
                    if drives.drives.count > 1 {
                        Button("Eject All") { drives.ejectAll() }
                            .buttonStyle(FilledPillStyle(color: .white.opacity(0.12), small: true))
                    }
                }
                .frame(height: 18)
                .padding(.horizontal, 4)
            }
            if drives.drives.isEmpty {
                Text("Nothing to eject").font(.system(size: 11)).foregroundColor(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FadingScroll {
                    VStack(spacing: 0) {
                        ForEach(drives.drives) { d in row(d) }
                    }
                }
            }
            if let p = drives.problem {
                Text(p).font(.system(size: 10)).foregroundColor(.orange).lineLimit(2).padding(.horizontal, 4)
            }
        }
    }

    private func row(_ d: Drive) -> some View {
        HStack(spacing: 8) {
            Button { drives.reveal(d) } label: {
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: d.url.path))
                        .resizable().frame(width: compact ? 20 : 26, height: compact ? 20 : 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(d.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        if !compact {
                            Text(d.detail).font(.system(size: 10).monospacedDigit()).foregroundColor(.white.opacity(0.5)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 6).padding(.vertical, compact ? 2 : 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(HoverRowStyle())
            .help("Show in Finder")
            if drives.ejecting.contains(d.url) {
                ProgressView().controlSize(.small).frame(width: 26, height: 26)
            } else {
                Button { drives.eject(d) } label: {
                    Sym(name: "eject.fill", size: 11)
                        .frame(width: 26, height: 26)
                        .contentShape(Circle())
                }
                .buttonStyle(CircleHighlightStyle())
                .help("Eject “\(d.name)”")
                .accessibilityLabel("Eject \(d.name)")
            }
        }
    }
}
