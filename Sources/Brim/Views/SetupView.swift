import AppKit
import SwiftUI

/// The welcome window: words and one button on the left, a card on the right.
struct SetupView: View {
    @ObservedObject var setup: Setup
    @ObservedObject var settings = Settings.shared
    var close: () -> Void

    static let size = CGSize(width: 872, height: 546)

    var body: some View {
        ZStack {
            Color(white: 0.095)
            SetupGrid()
            HStack(alignment: .center, spacing: 0) {
                words.frame(width: 300, alignment: .leading)
                Spacer(minLength: 0)
                card.frame(width: 465)
            }
            .padding(.horizontal, 27)
            VStack { Spacer(); dots }.padding(.bottom, 52)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    // MARK: Left

    private var place: String { setup.hasNotch ? "notch" : "top of the screen" }

    private var title: String {
        switch setup.page {
        case .welcome: return "Welcome to Brim"
        case .permissions: return "Permissions"
        case .ready: return "Brim is ready"
        }
    }

    private var detail: String {
        switch setup.page {
        case .welcome: return "Your music, calendar, files and more, one move of the pointer away."
        case .permissions: return "Allow the ones you want and skip the rest. macOS asks you to confirm each one."
        case .ready: return "Move the pointer to the \(place) to open Brim. Its menu-bar icon has Settings and Quit."
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 22, weight: .medium)).foregroundColor(.white.opacity(0.9))
                .accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 13.5)).foregroundColor(.white.opacity(0.62)).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            HStack(spacing: 14) {
                Button(setup.page == .ready ? "Start Using Brim" : "Next") { move(1) }
                    .buttonStyle(SetupMainButton())
                    .keyboardShortcut(.defaultAction)
                if setup.page != .welcome {
                    Button("Back") { move(-1) }
                        .buttonStyle(.plain).font(.system(size: 13)).foregroundColor(.white.opacity(0.62))
                }
            }
            .padding(.top, 17)
            if setup.page == .permissions {
                Text("Face Unlock and volume for each app ask for their own permission, only if you turn them on.")
                    .font(.system(size: 11.5)).foregroundColor(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 20)
            }
        }
    }

    private func move(_ by: Int) {
        guard let next = Setup.Page(rawValue: setup.page.rawValue + by) else { close(); return }
        withAnimation(.easeInOut(duration: 0.2)) { setup.page = next }
    }

    private var dots: some View {
        HStack(spacing: 10) {
            ForEach(Setup.Page.allCases, id: \.self) { p in
                Circle().fill(p == setup.page ? setupBlue : Color.white.opacity(0.15)).frame(width: 11, height: 11)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(setup.page.rawValue + 1) of \(Setup.Page.allCases.count)")
    }

    // MARK: Right

    @ViewBuilder private var card: some View {
        switch setup.page {
        case .welcome:
            SetupCard(rows: [
                ("music.note", "Music", "The song that's playing, with its cover and controls."),
                ("calendar", "Calendar and timer", "Your week, your reminders and a focus timer."),
                ("tray.full", "Files", "Drag anything up to keep it, convert it or AirDrop it."),
                ("cpu", "Your Mac", "Battery, processor, sound and clipboard at a glance.")
            ].map { SetupRow(symbol: $0.0, title: $0.1, detail: $0.2) { EmptyView() } })
        case .permissions:
            SetupCard(rows: setup.items.map { i in
                SetupRow(symbol: i.symbol, title: i.title, detail: i.detail) { status(i) }
            })
        case .ready:
            VStack(spacing: 0) {
                SetupPicture(hasNotch: setup.hasNotch).frame(height: 170)
                Divider().overlay(Color.white.opacity(0.1))
                SetupRow(symbol: "power", title: "Open at login", detail: "Brim starts by itself when you turn on your Mac.") {
                    Toggle("Open at login", isOn: $settings.launchAtLogin).labelsHidden().toggleStyle(.switch)
                }
            }
            .modifier(SetupCardFrame())
        }
    }

    @ViewBuilder private func status(_ i: Setup.Item) -> some View {
        switch setup.state(i) {
        case .granted:
            HStack(spacing: 6) {
                Text("Granted")
                Image(systemName: "checkmark.circle.fill").font(.system(size: 18))
                    .symbolRenderingMode(.palette).foregroundStyle(Color.black, Color.green)
            }
            .font(.system(size: 14.5)).foregroundColor(.green)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(i.title): granted")
        case .asking:
            ProgressView().controlSize(.small).accessibilityLabel("Waiting for your answer")
        case .ask:
            Button("Allow") { setup.press(i) }.buttonStyle(SetupSmallButton()).accessibilityLabel("Allow \(i.title)")
        case .denied:
            Button("Open Settings") { setup.press(i) }.buttonStyle(SetupSmallButton())
                .accessibilityLabel("\(i.title) is turned off. Open Settings")
        }
    }
}

private extension Setup.Item {
    var symbol: String {
        switch self {
        case .calendar: return "calendar"
        case .camera: return "camera"
        case .music, .spotify: return "music.note"
        }
    }
    var title: String {
        switch self {
        case .calendar: return "Calendar and Reminders"
        case .camera: return "Camera"
        case .music: return "Apple Music"
        case .spotify: return "Spotify"
        }
    }
    var detail: String {
        switch self {
        case .calendar: return "This allows Brim to show and add your events and reminders."
        case .camera: return "This allows Brim to be a mirror when you turn it on. Nothing is saved."
        case .music: return "This allows Brim to show the song and control it."
        case .spotify: return "This allows Brim to show the song and control it."
        }
    }
}

// MARK: Pieces

private let setupBlue = Color(red: 0.2, green: 0.46, blue: 0.95)

private struct SetupRow<Trailing: View>: View {
    var symbol: String
    var title: String
    var detail: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundColor(.white.opacity(0.85))
                .frame(width: 22, height: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 15)).foregroundColor(.white.opacity(0.9))
                Text(detail).font(.system(size: 13)).foregroundColor(.white.opacity(0.58))
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The same room for every answer, so a row keeps its height when it changes.
            .frame(width: Trailing.self == EmptyView.self ? nil : 255, alignment: .leading)
            Spacer(minLength: 0)
            trailing.frame(minHeight: 22)
        }
        .padding(.horizontal, 20).padding(.vertical, 18)
    }
}

private struct SetupCard<Trailing: View>: View {
    var rows: [SetupRow<Trailing>]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { i in
                if i > 0 { Divider().overlay(Color.white.opacity(0.1)) }
                rows[i]
            }
        }
        .modifier(SetupCardFrame())
    }
}

private struct SetupCardFrame: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .background(Color(white: 0.055))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.14)))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }
}

/// The top of a screen: Brick in the notch, and the pointer on its way there.
private struct SetupPicture: View {
    var hasNotch: Bool
    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.16, green: 0.24, blue: 0.5), Color(red: 0.36, green: 0.22, blue: 0.5)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Color.black.opacity(0.25).frame(height: 30)
            HStack(spacing: 0) {
                TimelineView(.animation(minimumInterval: 1.0 / 20)) { ctx in
                    PetCanvas(mood: .music, t: ctx.date.timeIntervalSinceReferenceDate)
                }
                .frame(width: 44 * PetCanvas.aspect, height: 44)
                Spacer(minLength: 0)
                Image(systemName: "music.note").font(.system(size: 17, weight: .semibold)).foregroundColor(.white)
            }
            .padding(.leading, 24).padding(.trailing, 28)
            .frame(width: 270, height: 56)
            .background(NotchShape(topRadius: 10, bottomRadius: 20).fill(Color.black))
            Image(systemName: "cursorarrow").font(.system(size: 26)).foregroundColor(.white)
                .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                .offset(x: 34, y: 84)
        }
        .accessibilityElement()
        .accessibilityLabel("The pointer moving up to the \(hasNotch ? "notch" : "top of the screen")")
    }
}

/// Faint squares that fade out behind the words.
private struct SetupGrid: View {
    var body: some View {
        Canvas { g, size in
            var p = Path()
            for x in stride(from: CGFloat(36), to: size.width, by: 45) { p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height)) }
            for y in stride(from: CGFloat(33), to: size.height, by: 45) { p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)) }
            g.stroke(p, with: .color(.white.opacity(0.05)), lineWidth: 1)
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0.1), .init(color: .black, location: 0.5)], startPoint: .leading, endPoint: .trailing))
        .accessibilityHidden(true)
    }
}

private struct SetupMainButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
            .padding(.horizontal, 16)
            .frame(minWidth: 99, minHeight: 30)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(setupBlue))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.15)))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

private struct SetupSmallButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium)).foregroundColor(.white)
            .fixedSize()
            .padding(.horizontal, 13).frame(height: 25)
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.28 : 0.17)))
            .contentShape(Capsule())
    }
}

// MARK: Window

final class SetupWindowController: NSObject, NSWindowDelegate {
    static let shared = SetupWindowController()
    private var window: NSWindow?
    private var onClose: () -> Void = {}

    /// `onClose` runs however the window is closed.
    func show(_ vm: NotchViewModel, onClose: @escaping () -> Void = {}) {
        if window == nil {
            self.onClose = onClose
            let w = Self.make(Setup(calendar: vm.calendar, camera: vm.camera, hasNotch: vm.hasNotch)) { [weak self] in self?.window?.close() }
            w.delegate = self
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    static func make(_ setup: Setup, close: @escaping () -> Void) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: SetupView.size),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Set Up Brim"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(rootView: SetupView(setup: setup, close: close))
        host.sizingOptions = [] // or it adds the hidden title bar's height
        w.contentView = host
        w.setContentSize(SetupView.size)
        return w
    }

    func windowWillClose(_ notification: Notification) {
        window = nil // a fresh start, and no more checking, next time
        onClose()
        onClose = {}
    }
}
