import SwiftUI

/// The Clipboard tab: a line to jot things down, what's kept, then what was copied.
struct ClipboardView: View {
    @ObservedObject var clipboard: ClipboardHistory
    @ObservedObject var pins: Pins
    @ObservedObject var settings: Settings

    var body: some View {
        VStack(spacing: 4) {
            if settings.showNotes { field }
            if clipboard.items.isEmpty && pins.all.isEmpty {
                VStack(spacing: 3) {
                    Text("Nothing copied yet").font(.system(size: 13, weight: .semibold))
                    Text("Copy something and it shows up here. Passwords from password managers are skipped.")
                        .font(.system(size: 11)).foregroundColor(.white.opacity(0.5)).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FadingScroll {
                    LazyVStack(spacing: 0) {
                        ForEach(pins.all) { p in ClipRow(clipboard: clipboard, pins: pins, item: pins.item(p), pin: p).transition(.melt(scale: 0.9)) }
                        ForEach(clipboard.items.filter { !pins.isPinned($0) }) { i in ClipRow(clipboard: clipboard, pins: pins, item: i, pin: nil).transition(.melt(scale: 0.9)) }
                    }
                    .padding(.bottom, 10)
                    .animation(Motion.page, value: pins.all.map(\.id))
                    .animation(Motion.page, value: clipboard.items.map(\.id))
                }
            }
        }
    }

    private var field: some View {
        HStack(spacing: 6) {
            Sym(name: pins.editing == nil ? "note.text" : "pencil", size: 10.5, color: .yellow.opacity(0.8))
            TextField("Jot something down…", text: $pins.draft)
                .textFieldStyle(.plain).font(.system(size: 11.5))
                .onSubmit { pins.saveDraft() }
            if !pins.draft.isEmpty {
                if pins.editing != nil {
                    Button("Cancel") { pins.stopEditing() }.buttonStyle(FilledPillStyle(color: .white.opacity(0.12), small: true))
                }
                Button("Keep") { pins.saveDraft() }.buttonStyle(FilledPillStyle(color: .yellow, textColor: .black, small: true))
            }
        }
        .padding(.horizontal, 9).frame(height: 24)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: NotchViewModel.innerRadius, style: .continuous))
    }
}

/// One line: click to copy. Links open, colours show themselves, and anything can be pinned.
private struct ClipRow: View {
    @ObservedObject var clipboard: ClipboardHistory
    let pins: Pins
    let item: ClipboardHistory.Item
    /// Set if this one is kept.
    let pin: Pins.Pin?
    @StateObject private var hover = HoverFlag()

    var body: some View {
        let smart = item.kind == .text ? SmartText(item.text) : nil
        HStack(spacing: 2) {
            Button { clipboard.copy(item) } label: {
                HStack(spacing: 8) {
                    icon(smart).frame(width: 14)
                    Text(item.text.oneLine).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 8)
                }
                .padding(.leading, 9).frame(height: 25)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            trailing(smart)
        }
        .padding(.trailing, 5)
        .background(RoundedRectangle(cornerRadius: 12.5, style: .continuous).fill(Color.white.opacity(hover.on ? 0.09 : 0)))
        .animation(Motion.glow, value: hover.on)
        .pointerHover(hover)
        .contextMenu {
            Button("Copy") { clipboard.copy(item) }
            if case .link(let u) = smart {
                Button("Open Link") { NSWorkspace.shared.open(u) }
                if let clean = SmartText.untracked(u) { Button("Copy Without Trackers") { clipboard.store(text: clean.absoluteString) } }
            }
            if case .color(let c) = smart { Button("Copy as \(SmartText.other(c, than: item.text))") { clipboard.store(text: SmartText.other(c, than: item.text)) } }
            Divider()
            if let pin {
                if item.kind == .text { Button("Edit") { pins.edit(pin) } }
                Button("Remove") { pins.remove(pin) }
            } else {
                Button("Pin") { pins.toggle(item) }
                Button("Remove") { clipboard.remove(item) }
            }
            Button("Clear History") { clipboard.clear() }
        }
    }

    @ViewBuilder private func icon(_ smart: SmartText?) -> some View {
        if case .color(let c) = smart {
            Circle().fill(Color(nsColor: c)).frame(width: 12, height: 12).overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
        } else if let pin {
            Sym(name: pin.isNote ? "note.text" : "pin.fill", size: 10, weight: .regular, color: .yellow.opacity(0.85))
        } else {
            Sym(name: symbol(smart), size: 10, weight: .regular, color: .white.opacity(0.45))
        }
    }

    private func symbol(_ smart: SmartText?) -> String {
        switch smart {
        case .link: return "link"
        case .email: return "envelope.fill"
        default: return item.symbol
        }
    }

    @ViewBuilder private func trailing(_ smart: SmartText?) -> some View {
        if clipboard.lastCopiedID == item.id || (pin != nil && clipboard.copiedFrom == item.id) {
            Text("Copied").font(.system(size: 10, weight: .medium)).foregroundColor(.green).padding(.trailing, 4)
        } else if clipboard.wordless == item.id {
            Text("No text in it").font(.system(size: 10, weight: .medium)).foregroundColor(.white.opacity(0.5)).padding(.trailing, 4)
        } else {
            if item.kind == .image {
                action("text.viewfinder", "Copy the text in the picture") { clipboard.copyText(in: item) }
                    .opacity(clipboard.reading == item.id ? 0.4 : 1)
            }
            switch smart {
            case .link(let u):
                if let clean = SmartText.untracked(u) {
                    action("scissors", "Copy the link without its trackers") { clipboard.store(text: clean.absoluteString) }
                }
                action("arrow.up.right", "Open the link") { NSWorkspace.shared.open(u) }
            case .email(let a): action("square.and.pencil", "Write to them") { if let u = URL(string: "mailto:" + a) { NSWorkspace.shared.open(u) } }
            case .color(let c):
                let other = SmartText.other(c, than: item.text)
                action("arrow.left.arrow.right", "Copy as \(other)") { clipboard.store(text: other) }
            case nil: EmptyView()
            }
            if hover.on {
                if let pin {
                    action("xmark", pin.isNote ? "Throw the note away" : "Unpin") { pins.remove(pin) }
                } else {
                    action("pin", "Keep it here") { pins.toggle(item) }
                }
            } else if pin == nil {
                Text(Date().timeIntervalSince(item.date) < 10 ? "now" : item.date.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)))
                    .font(.system(size: 10, weight: .medium)).foregroundColor(.white.opacity(0.4)).lineLimit(1).fixedSize().padding(.trailing, 4)
            }
        }
    }

    private func action(_ symbol: String, _ help: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Sym(name: symbol, size: 9.5, color: .white.opacity(0.75)).frame(width: 22, height: 22).contentShape(Circle())
        }
        .buttonStyle(CircleHighlightStyle())
        .help(help).accessibilityLabel(help)
    }
}
