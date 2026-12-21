import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Clipboard

struct ClipboardView: View {
    @ObservedObject var clipboard: ClipboardHistory
    private var copiedID: UUID? { clipboard.lastCopiedID }

    var body: some View {
        if clipboard.items.isEmpty {
            EmptyState(symbol: "doc.on.clipboard", title: "Clipboard history is empty",
                       detail: "Copy some text and it shows up here. Passwords from password managers are skipped.")
        } else {
            FadingScroll {
                LazyVStack(spacing: 0) {
                    ForEach(clipboard.items) { item in
                        Button {
                            clipboard.copy(item)
                        } label: {
                            HStack(spacing: 8) {
                                Sym(name: item.symbol, size: 10, weight: .regular, color: .white.opacity(0.45))
                                Text(item.text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ⏎ "))
                                    .font(.system(size: 12))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 8)
                                Text(copiedID == item.id ? "Copied" : (Date().timeIntervalSince(item.date) < 10 ? "now" : item.date.formatted(.relative(presentation: .numeric, unitsStyle: .narrow))))
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(copiedID == item.id ? .green : .white.opacity(0.4))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(HoverRowStyle())
                        .contextMenu {
                            Button("Copy") { clipboard.copy(item) }
                            Button("Remove") { clipboard.remove(item) }
                            Divider()
                            Button("Clear All") { clipboard.clear() }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Shelf

struct ShelfView: View {
    @ObservedObject var shelf: Shelf
    var targeted: Bool

    var body: some View {
        if shelf.urls.isEmpty {
            RoundedRectangle(cornerRadius: NotchViewModel.innerRadius, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                .foregroundColor(.white.opacity(targeted ? 0.8 : 0.3))
                .overlay {
                    VStack(spacing: 4) {
                        Sym(name: "tray.and.arrow.down.fill", size: 20, weight: .regular, color: .white.opacity(targeted ? 1 : 0.7))
                        Text("Drop anything here").font(.system(size: 13, weight: .semibold))
                        Text("Files, photos, links or text. Drag them out again when you need them.")
                            .font(.system(size: 11)).foregroundColor(.white.opacity(0.5))
                    }
                }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(shelf.urls, id: \.self) { url in ShelfItem(url: url, shelf: shelf) }
                    }
                    .padding(.vertical, 2)
                }
                HStack(spacing: 8) {
                    Text("\(shelf.urls.count) item\(shelf.urls.count == 1 ? "" : "s") · drag out to use")
                        .font(.system(size: 11)).foregroundColor(.white.opacity(0.5))
                    Spacer()
                    smallButton("AirDrop", "airplayaudio") { shelf.airDrop() }
                    smallButton("Clear", "xmark") { shelf.clear() }
                }
            }
        }
    }

    private func smallButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) { Sym(name: symbol, size: 10); Text(title) }
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Color.white.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
    }
}

/// A small preview of what's in a file (photos show the photo), or its icon until there is one.
struct FilePicture: View {
    let url: URL
    let side: CGFloat
    @StateObject private var preview = Preview()

    var body: some View {
        Group {
            if let i = preview.image {
                Image(nsImage: i).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().interpolation(.high)
            }
        }
        .frame(width: side, height: side)
        .onAppear { preview.load(url, side) }
    }

    private final class Preview: ObservableObject {
        @Published var image: NSImage?
        func load(_ url: URL, _ side: CGFloat) {
            guard image == nil, let k = ConvertKind(url: url), [.image, .video, .pdf].contains(k) else { return }
            let r = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side), scale: 2, representationTypes: .thumbnail)
            QLThumbnailGenerator.shared.generateBestRepresentation(for: r) { [weak self] t, _ in
                guard let t else { return }
                DispatchQueue.main.async { self?.image = t.nsImage }
            }
        }
    }
}

struct ShelfItem: View {
    let url: URL
    @ObservedObject var shelf: Shelf

    var body: some View {
        VStack(spacing: 4) {
            FilePicture(url: url, side: 36)
            Text(Shelf.owns(url) && ["webloc", "txt"].contains(url.pathExtension) ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent)
                .font(.system(size: 10.5))
                .lineLimit(1).truncationMode(.middle)
                .multilineTextAlignment(.center)
                .frame(width: 78)
        }
        .padding(4)
        .overlay(alignment: .topTrailing) {
            Button { shelf.remove(url) } label: {
                Sym(name: "xmark.circle.fill", size: 13, weight: .regular, color: .white.opacity(0.55))
            }
            .buttonStyle(PressScaleStyle())
            .padding(2)
        }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .onDrag { Shelf.provider(for: url) }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("AirDrop") { shelf.airDrop([url]) }
            Divider()
            Button("Remove from Shelf") { shelf.remove(url) }
        }
        .help(url.path)
    }
}

// MARK: - AI usage

struct AIUsageView: View {
    @ObservedObject var ai: AIUsage

    var body: some View {
        if !ai.available && ai.lastUpdated != nil {
            EmptyState(symbol: "sparkles", title: "No Claude Code usage found",
                       detail: "Brim reads Claude Code's local logs in ~/.claude. Nothing leaves your Mac.")
        } else {
            HStack(spacing: 14) {
                stat("Last 5 hours", ai.window, accent: .purple)
                Hairline()
                stat("Today", ai.today, accent: .blue)
            }
            // Top right, beside "Today": the bottom is where the numbers run when the page is short.
            .overlay(alignment: .topTrailing) {
                if let last = ai.lastUpdated {
                    Text("Updated \(last.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 9.5)).foregroundColor(.white.opacity(0.4)).padding(.top, 5)
                }
            }
            .onAppear { ai.refresh() }
        }
    }

    private func stat(_ title: String, _ t: AIUsage.Totals, accent: Color) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) { Sym(name: "sparkles", size: 11, color: accent); Text(title) }.font(.system(size: 11, weight: .semibold)).foregroundColor(accent)
                Text(AIUsage.compact(t.total))
                    .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                    .redacted(reason: ai.lastUpdated == nil ? .placeholder : [])
                Text("tokens · \(t.messages) responses")
                    .font(.system(size: 11)).foregroundColor(.white.opacity(0.55))
                Text("in \(AIUsage.compact(t.input)) · out \(AIUsage.compact(t.output)) · cache \(AIUsage.compact(t.cacheRead + t.cacheWrite))")
                    .font(.system(size: 10).monospacedDigit()).foregroundColor(.white.opacity(0.4))
            }
        }
    }
}

struct EmptyState: View {
    var symbol: String
    var title: String
    var detail: String
    var body: some View {
        VStack(spacing: 6) {
            Sym(name: symbol, size: 24, weight: .regular, color: .white.opacity(0.4))
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(detail).font(.system(size: 11)).foregroundColor(.white.opacity(0.5)).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
