import AppKit
import SwiftUI

/// After a file lands on Convert: the file on the left, its formats on the right.
struct ConvertView: View {
    @ObservedObject var session: ConvertSession
    var close: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            fileInfo.frame(width: 150)
            Hairline()
            VStack(alignment: .leading, spacing: 8) { right }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
                Sym(name: "xmark", size: 9, weight: .bold, color: .white.opacity(0.6)).frame(width: 20, height: 20)
            }
            .buttonStyle(CircleHighlightStyle())
            .help("Close")
            .accessibilityLabel("Close")
        }
        .padding(.vertical, 2)
    }

    private var fileInfo: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: session.files[0].path))
                .resizable().interpolation(.high).frame(width: 48, height: 48)
            Text(session.files.count == 1 ? session.files[0].lastPathComponent : "\(session.files.count) files")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(2).multilineTextAlignment(.center).truncationMode(.middle)
            Text(session.kind.label)
                .font(.system(size: 10.5, weight: .medium)).foregroundColor(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var right: some View {
        switch session.state {
        case .choose:
            Text("Convert to").font(.system(size: 11, weight: .semibold)).foregroundColor(.white.opacity(0.55))
            HStack(spacing: 6) {
                ForEach(session.targets) { t in
                    Button(t.title) { session.run(t) }
                        .buttonStyle(FormatPillStyle())
                }
            }
            if let hint { Text(hint).font(.system(size: 10.5, weight: .medium)).foregroundColor(.white.opacity(0.45)) }
        case .working(let t, let done):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Converting to \(t.title)…" + (session.files.count > 1 ? " \(done) of \(session.files.count)" : ""))
                    .font(.system(size: 12, weight: .semibold))
            }
        case .done(let urls):
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 14, weight: .semibold))
                    .symbolRenderingMode(.palette).foregroundStyle(.black, .green)
                Text(urls.count == 1 ? "Saved \(urls[0].lastPathComponent)" : "Saved \(urls.count) files")
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            }
            Text("In \(urls.first?.deletingLastPathComponent().lastPathComponent ?? "")")
                .font(.system(size: 10.5, weight: .medium)).foregroundColor(.white.opacity(0.45)).lineLimit(1)
            HStack(spacing: 6) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) }
                    .buttonStyle(FilledPillStyle(color: .white, textColor: .black, small: true))
                if urls.count == 1 {
                    Button("Open") { NSWorkspace.shared.open(urls[0]) }.buttonStyle(FormatPillStyle())
                }
                Button("Another format") { session.reset() }.buttonStyle(FormatPillStyle())
            }
        case .failed(let message):
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12, weight: .semibold))
                    .symbolRenderingMode(.palette).foregroundStyle(.black, .orange)
                Text(message).font(.system(size: 11.5, weight: .semibold)).lineLimit(2)
            }
            Button("Try another format") { session.reset() }.buttonStyle(FormatPillStyle())
        }
    }

    private var hint: String? {
        switch session.kind {
        case .document: return "PDF keeps the fonts, colours, tables and pictures."
        case .pdf: return "Each page becomes its own picture."
        case .video: return "M4A keeps only the sound."
        default: return nil
        }
    }
}

/// Small translucent capsule that brightens under the pointer.
struct FormatPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Pill(configuration: configuration) }
    private struct Pill: View {
        let configuration: Configuration
        @StateObject private var hover = HoverFlag()
        var body: some View {
            configuration.label
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1).fixedSize()
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .frame(height: 22)
                .background(Color.white.opacity(configuration.isPressed ? 0.28 : (hover.on ? 0.2 : 0.1)), in: Capsule())
                .contentShape(Capsule())
                .pointerHover(hover)
        }
    }
}
