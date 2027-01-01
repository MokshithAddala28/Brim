import SwiftUI

/// The command bar, where a tab's page would be: a field, and what fits what's typed.
struct CommandBarView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var bar: CommandBar
    @Namespace private var rows

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 7) {
                Sym(name: "magnifyingglass", size: 12, color: .white.opacity(0.5))
                CommandField(bar: bar, run: { vm.runCommand() }, cancel: { vm.closeCommandBar() })
            }
            .padding(.horizontal, 10).frame(height: 26)
            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: NotchViewModel.innerRadius, style: .continuous))
            ScrollViewReader { scroll in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(Array(bar.results.enumerated()), id: \.offset) { i, r in row(r, i).id(i) }
                    }
                }
                .onChange(of: bar.selected) { i in withAnimation(Motion.page) { scroll.scrollTo(i) } }
            }
        }
    }

    private func row(_ r: CommandBar.Result, _ i: Int) -> some View {
        let lit = i == bar.selected
        return Button { bar.selected = i; vm.runCommand() } label: {
            HStack(spacing: 8) {
                Group {
                    if let app = r.app, !SelfTest.isActive {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 16, height: 16)
                    } else {
                        Sym(name: r.symbol, size: 11, color: r.color.map { Color(nsColor: $0) } ?? .white.opacity(lit ? 1 : 0.6))
                    }
                }
                .frame(width: 18)
                Text(r.title).font(.system(size: 12.5, weight: lit ? .semibold : .medium)).lineLimit(1)
                Spacer(minLength: 8)
                Text(r.hint).font(.system(size: 10.5, weight: .medium)).foregroundColor(.white.opacity(lit ? 0.6 : 0.35)).lineLimit(1).fixedSize()
                if lit { Sym(name: "return", size: 9, color: .white.opacity(0.6)) }
            }
            .padding(.horizontal, 9).frame(height: 23)
            .background { if lit { Capsule().fill(Color.white.opacity(0.13)).matchedGeometryEffect(id: "lit", in: rows) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(Motion.calm ? nil : .spring(response: 0.22, dampingFraction: 0.8), value: bar.selected)
    }
}

/// A plain AppKit field: it takes the keyboard by itself, and hears the arrow keys, Return and Escape.
private struct CommandField: NSViewRepresentable {
    @ObservedObject var bar: CommandBar
    var run: () -> Void
    var cancel: () -> Void

    final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self, let w = self.window else { return }
                w.makeKey()
                w.makeFirstResponder(self)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let f = Field()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.appearance = NSAppearance(named: .darkAqua)
        f.font = .systemFont(ofSize: 13, weight: .medium)
        f.textColor = .white
        f.placeholderAttributedString = NSAttributedString(string: "What do you need?", attributes: [
            .foregroundColor: NSColor.white.withAlphaComponent(0.4), .font: NSFont.systemFont(ofSize: 13, weight: .medium)])
        f.cell?.isScrollable = true
        f.cell?.usesSingleLineMode = true
        f.delegate = context.coordinator
        f.setAccessibilityLabel("Command")
        return f
    }

    func updateNSView(_ f: Field, context: Context) {
        context.coordinator.view = self
        guard f.stringValue != bar.text else { return }
        f.stringValue = bar.text
        f.currentEditor()?.selectedRange = NSRange(location: (bar.text as NSString).length, length: 0)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var view: CommandField
        init(_ v: CommandField) { view = v }

        func controlTextDidChange(_ n: Notification) {
            if let f = n.object as? NSTextField { view.bar.text = f.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.moveUp(_:)): view.bar.move(-1)
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)): view.bar.move(1)
            case #selector(NSResponder.insertNewline(_:)): view.run()
            case #selector(NSResponder.cancelOperation(_:)): view.cancel()
            default: return false
            }
            return true
        }
    }
}
