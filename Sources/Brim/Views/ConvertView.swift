import AppKit
import SwiftUI

/// After files land on Convert: the files on the left, every format they can become on the right.
/// Pick as many as you like.
struct ConvertView: View {
    @ObservedObject var session: ConvertSession
    var close: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            fileInfo.frame(width: 92)
            Hairline()
            right
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .transition(.melt(scale: 0.94, blur: 6))
        }
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
                Sym(name: "xmark", size: 9, weight: .bold, color: .white.opacity(0.6)).frame(width: 20, height: 20)
            }
            .buttonStyle(CircleHighlightStyle())
            .help("Close")
            .accessibilityLabel("Close")
        }
        .animation(Motion.page, value: session.state)
    }

    private var fileInfo: some View {
        VStack(spacing: 5) {
            ZStack {
                // Several files: up to three, fanned out.
                ForEach(Array(session.files.prefix(3).enumerated().reversed()), id: \.element) { i, url in
                    FilePicture(url: url, side: 40)
                        .rotationEffect(.degrees(session.files.count == 1 ? 0 : [-6, 5, 13][i]))
                        .offset(x: session.files.count == 1 ? 0 : [-7, 2, 10][i])
                }
            }
            Text(session.files.count == 1 ? session.files[0].lastPathComponent : "\(session.files.count) files")
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1).truncationMode(.middle)
            Text(kinds).font(.system(size: 10, weight: .medium)).foregroundColor(.white.opacity(0.5)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var kinds: String {
        let all = Set(session.items.map(\.kind.label))
        return all.count == 1 ? all.first! : "Mixed"
    }

    @ViewBuilder private var right: some View {
        switch session.state {
        case .choose, .checking: choose
        case .confirm(let losses): confirm(losses)
        case .working(let done, let all):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(all == 1 ? "Converting…" : "Converting \(min(done + 1, all)) of \(all)…").font(.system(size: 12, weight: .semibold))
            }
        case .done(let urls, let failures): done(urls, failures)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                status("exclamationmark.triangle.fill", .orange, message)
                Button("Try another format") { session.reset() }.buttonStyle(FormatPillStyle())
            }
        }
    }

    private var choose: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(session.chosen.isEmpty ? "Convert to" : session.count == 1 ? "1 new file" : "\(session.count) new files")
                    .font(.system(size: 11, weight: .semibold)).foregroundColor(.white.opacity(0.55))
                Spacer(minLength: 0)
                Button("Convert") { session.start() }
                    .buttonStyle(FilledPillStyle(color: .white, textColor: .black, small: true))
                    .disabled(session.isWorking)
                    .opacity(session.chosen.isEmpty ? 0 : 1)
                    .accessibilityHidden(session.chosen.isEmpty)
            }
            .frame(height: 20)
            .padding(.trailing, 26) // the close button
            FadingScroll {
                VStack(alignment: .leading, spacing: 6) {
                    let groups = ConvertTarget.Group.allCases.map { g in (g, session.targets.filter { $0.group == g }) }.filter { !$0.1.isEmpty }
                    ForEach(groups, id: \.0) { group, targets in
                        if groups.count > 1 {
                            Text(group.rawValue).font(.system(size: 10, weight: .semibold)).foregroundColor(.white.opacity(0.4))
                        }
                        FlowLayout(spacing: 5) {
                            ForEach(targets) { t in
                                Button(t.title) { session.toggle(t) }
                                    .buttonStyle(FormatPillStyle(on: session.chosen.contains(t)))
                                    .accessibilityAddTraits(session.chosen.contains(t) ? .isSelected : [])
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 14)
            }
        }
    }

    /// One line per thing lost, then go on or go back.
    private func confirm(_ losses: [ConvertSession.Loss]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Some quality will change").font(.system(size: 12, weight: .semibold))
            ForEach(losses.prefix(2)) { l in
                (Text(l.titles.joined(separator: ", ")).foregroundColor(.white.opacity(0.85)) + Text("  " + l.what).foregroundColor(.white.opacity(0.5)))
                    .font(.system(size: 10.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
            }
            HStack(spacing: 6) {
                Button("Continue") { session.proceed() }.buttonStyle(FormatPillStyle(on: true))
                Button("Cancel") { session.reset() }.buttonStyle(FormatPillStyle())
                if losses.count > 2 {
                    Text("+\(losses.count - 2) more").font(.system(size: 10.5, weight: .medium)).foregroundColor(.white.opacity(0.45))
                }
            }
            .padding(.top, 3)
        }
        .help(losses.map { $0.titles.joined(separator: ", ") + ": " + $0.what }.joined(separator: "\n"))
    }

    private func done(_ urls: [URL], _ failures: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            status("checkmark.circle.fill", .green, urls.count == 1 ? "Saved \(urls[0].lastPathComponent)" : "Saved \(urls.count) files")
            Text(failures.isEmpty ? "In \(urls.first?.deletingLastPathComponent().lastPathComponent ?? "")" : "\(failures.count) didn't work. \(failures[0])")
                .font(.system(size: 10.5, weight: .medium)).foregroundColor(.white.opacity(0.45)).lineLimit(1).truncationMode(.middle)
                .help(failures.joined(separator: "\n"))
            HStack(spacing: 6) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) }.buttonStyle(FormatPillStyle(on: true))
                if urls.count == 1 {
                    Button("Open") { NSWorkspace.shared.open(urls[0]) }.buttonStyle(FormatPillStyle())
                }
                Button("Convert again") { session.reset() }.buttonStyle(FormatPillStyle())
            }
        }
    }

    private func status(_ symbol: String, _ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .symbolRenderingMode(.palette).foregroundStyle(.black, color)
            Text(text).font(.system(size: 12, weight: .semibold)).lineLimit(2).truncationMode(.middle)
        }
        .padding(.trailing, 22)
    }
}

/// Lays views out in rows, starting a new one when the width runs out.
struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(subviews, width: proposal.width ?? .infinity) { _, _ in }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = place(subviews, width: bounds.width) { v, p in v.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified) }
    }

    private func place(_ subviews: Subviews, width: CGFloat, _ put: (LayoutSubview, CGPoint) -> Void) -> CGSize {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += row + spacing; row = 0 }
            put(v, CGPoint(x: x, y: y))
            x += s.width + spacing
            row = max(row, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: widest, height: y + row)
    }
}

/// Small translucent capsule that brightens under the pointer; white when `on`.
struct FormatPillStyle: ButtonStyle {
    var on = false
    func makeBody(configuration: Configuration) -> some View { Pill(configuration: configuration, on: on) }
    private struct Pill: View {
        let configuration: Configuration
        let on: Bool
        @StateObject private var hover = HoverFlag()
        var body: some View {
            configuration.label
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1).fixedSize()
                .foregroundColor(on ? .black : .white)
                .padding(.horizontal, 10)
                .frame(height: 22)
                .background(Color.white.opacity(on ? (configuration.isPressed ? 0.75 : 0.95) : configuration.isPressed ? 0.28 : (hover.on ? 0.2 : 0.1)), in: Capsule())
                .contentShape(Capsule())
                .pointerHover(hover)
        }
    }
}
