import SwiftUI

struct ExpandedView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var updates = UpdateChecker.shared
    @StateObject private var scrub = TabScrub()
    @StateObject private var turn = PageTurn()
    @Namespace private var tabs

    /// What's under the header right now. Changing it turns the page.
    private var page: String {
        if vm.isDragging { return "drop" }
        if vm.command.isOpen { return "command" }
        if vm.convert != nil { return "convert" }
        return (vm.isVisible(vm.tab) ? vm.tab : .home).rawValue
    }

    /// Width of each side of the header, left and right of the camera.
    private var wingWidth: CGFloat { vm.headerWingWidth }

    var body: some View {
        let _ = turn.turn(to: page, among: (vm.headerTabs.left + vm.headerTabs.right).map(\.rawValue))
        VStack(spacing: 4) {
            header
            ZStack(alignment: .top) {
                content
                    .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
                    .id(page)
                    .transition(.page(turn))
            }
            .animation(Motion.page, value: page)
            // minHeight 0: something taller than the page is cut off, never pushed over the tabs.
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            .frame(maxWidth: .infinity)
            .clipShape(PageClip())
        }
        .padding(.horizontal, NotchViewModel.margin)
        .padding(.bottom, NotchViewModel.margin)
        .overlay(alignment: .bottom) {
            if let toast = vm.toast {
                Text(toast)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Color.white, in: Capsule())
                    .shadow(color: .black.opacity(0.4), radius: 8, y: 2)
                    .padding(.bottom, 18)
                    .transition(.melt(scale: 0.5, blur: 6, shift: CGSize(width: 0, height: 24), anchor: .bottom))
            } else if let p = vm.popup, p.isLevel {
                LevelPill(popup: p, bumps: vm.popups.bumps)
                    .padding(.bottom, 14)
                    .transition(.melt(scale: 0.5, blur: 6, shift: CGSize(width: 0, height: 24), anchor: .bottom))
            }
        }
        .animation(Motion.island, value: vm.toast)
        .animation(Motion.island, value: vm.popup?.kind)
    }

    @ViewBuilder private var content: some View {
        if vm.isDragging {
            DropZonesView(vm: vm)
        } else if vm.command.isOpen {
            CommandBarView(vm: vm, bar: vm.command)
        } else if let c = vm.convert {
            ConvertView(session: c) { withAnimation(Motion.page) { vm.convert = nil } }
        } else {
            switch vm.isVisible(vm.tab) ? vm.tab : .home {
            case .home: HomeView(vm: vm)
            case .calendar: CalendarView(cal: vm.calendar, weather: vm.weather) { vm.join($0) }
            case .timer: TimerTab(vm: vm)
            case .system: SystemView(system: vm.system, settings: vm.settings, size: vm.panelSize)
            case .sound: SoundView(audio: vm.audio, apps: vm.appVolumes, settings: vm.settings)
            case .drives: DrivesView(drives: vm.drives)
            case .clipboard: ClipboardView(clipboard: vm.clipboard, pins: vm.pins, settings: vm.settings)
            case .shelf: ShelfView(shelf: vm.shelf, targeted: false)
            case .ai: AIUsageView(ai: vm.ai)
            }
        }
    }

    /// The strip beside the camera, the same height as the menu bar notch, so the
    /// panel reads as the bar continuing down rather than a box under it.
    private var header: some View {
        HStack(spacing: 0) {
            Group {
                if vm.isDragging {
                    Text("Drop it below")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.7))
                        .lineLimit(1)
                        .transition(.opacity.animation(Motion.glow.delay(0.08)))
                } else {
                    TabStrip(vm: vm, tabs: vm.headerTabs.left, scrub: scrub, ns: tabs)
                        .transition(.opacity.animation(.easeOut(duration: 0.08)))
                }
            }
            .frame(width: wingWidth, alignment: .leading)
            Spacer(minLength: 0)
            splitStatus.frame(width: wingWidth, alignment: .trailing)
        }
        .frame(height: vm.headerHeight)
        .coordinateSpace(name: "tabs")
    }

    /// Compact and Standard: the rest of the tabs, then the update button if one is waiting, then the gear.
    private var splitStatus: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            if !vm.isDragging { TabStrip(vm: vm, tabs: vm.headerTabs.right, scrub: scrub, ns: tabs) }
            if vm.splitUpdateShown {
                Button { if updates.availableVersion != nil { updates.install() } } label: {
                    Sym(name: "arrow.down.circle.fill", size: 12, color: .green)
                        .frame(width: 21, height: 21)
                        .contentShape(Circle())
                }
                .buttonStyle(HoverCapsuleStyle(enabled: true))
                .help(updates.availableVersion.map { "Install Brim \($0); Brim restarts when it's done" } ?? "Updating Brim")
                .accessibilityLabel("Install update")
            }
            settingsButton
        }
    }

    private var settingsButton: some View {
        Button { vm.openSettings() } label: {
            Sym(name: "gearshape.fill", size: 11, color: .white.opacity(0.6))
                .frame(width: 21, height: 21)
                .contentShape(Circle())
        }
        .buttonStyle(HoverCapsuleStyle(enabled: true))
        .help("Settings")
        .accessibilityLabel("Settings")
    }
}

/// Cuts a page off above and below. At the sides the notch's own outline does, so a page can slide all the way.
private struct PageClip: Shape {
    func path(in r: CGRect) -> Path { Path(r.insetBy(dx: -60, dy: 0)) }
}

/// Plain control that shows a faint capsule while the pointer is over it.
struct HoverCapsuleStyle: ButtonStyle {
    var enabled: Bool
    func makeBody(configuration: Configuration) -> some View {
        HoverCapsule(configuration: configuration, enabled: enabled)
    }
    private struct HoverCapsule: View {
        let configuration: Configuration
        let enabled: Bool
        @StateObject private var hover = HoverFlag()
        var body: some View {
            configuration.label
                .background(Capsule().fill(Color.white.opacity(enabled && hover.on ? 0.16 : 0)))
                .scaleEffect(configuration.isPressed ? 0.86 : enabled && hover.on ? 1.06 : 1)
                .animation(Motion.snap, value: configuration.isPressed)
                .animation(Motion.snap, value: hover.on)
                .pointerHover(hover)
        }
    }
}

/// Hover state without the @State macro (not available with the command-line tools).
final class HoverFlag: ObservableObject {
    @Published var on = false
    /// Last known frame, for pointer hit tests; not published, so it never redraws.
    var frame: CGRect = .null
}

/// Thin line that separates side-by-side sections; no boxes.
struct Hairline: View {
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1).padding(.vertical, 6)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        // Sections sit straight on the black; spacing and hairlines separate them.
        content
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct IconButton: View {
    var symbol: String
    var size: CGFloat = 14
    var color: Color = .white
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            SwapSym(name: symbol, size: size, color: color)
                .frame(width: size + 16, height: size + 16)
                .contentShape(Circle())
        }
        .buttonStyle(CircleHighlightStyle())
    }
}


/// SF Symbol with its colour baked into the image (palette rendering), so every
/// layer of every symbol is tinted reliably — some symbols ignored foregroundColor.
struct Sym: View {
    let name: String
    var size: CGFloat = 13
    var weight: NSFont.Weight = .semibold
    var color: Color = .white
    /// How much of it is lit, for symbols that can show a level, like a speaker's waves.
    var lit = 1.0

    var body: some View {
        if let img = NSImage(systemSymbolName: name, variableValue: lit, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight)
                .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(color)]))) {
            Image(nsImage: img)
        }
    }
}

/// List row with no box of its own: a soft highlight appears under the pointer.
struct HoverRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }
    private struct Row: View {
        let configuration: Configuration
        @StateObject private var hover = HoverFlag()
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: NotchViewModel.innerRadius, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.16 : (hover.on ? 0.09 : 0))))
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(Motion.snap, value: configuration.isPressed)
                .animation(Motion.glow, value: hover.on)
                .pointerHover(hover)
        }
    }
}

/// Vertical scroll area whose last line fades out at the panel's edge instead of being cut.
struct FadingScroll<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) { content }
            .mask(VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
            })
    }
}

/// The tab icons. Click one, or press on the white capsule (or anywhere in the strip)
/// and slide across: the capsule follows and the page changes under the pointer.
struct TabStrip: View {
    @ObservedObject var vm: NotchViewModel
    /// The tabs in this strip (Compact splits them across both sides of the camera).
    var tabs: [NotchTab]
    /// Shared by both strips, so a drag carries on from one side of the camera to the other.
    let scrub: TabScrub
    let ns: Namespace.ID

    var body: some View {
        let visible = tabs
        let titles = vm.showsTabTitles
        HStack(spacing: 0) {
            ForEach(visible) { t in
                let selected = vm.tab == t && !vm.command.isOpen
                Button { select(t) } label: {
                    HStack(spacing: 5) {
                        Sym(name: t.symbol, size: 11, color: selected ? .white : .white.opacity(0.55))
                            .pops(on: selected, by: selected ? 0.24 : 0)
                        if selected && titles {
                            Text(t.title).font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                                .lineLimit(1).fixedSize()
                        }
                    }
                    .padding(.horizontal, selected && titles ? 8 : 0)
                    .frame(minWidth: 23)
                    .frame(height: 23)
                    .background {
                        if selected {
                            Capsule().fill(Color.white.opacity(0.16)).matchedGeometryEffect(id: "selected", in: ns)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(HoverCapsuleStyle(enabled: !selected))
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { scrub.frames[t] = g.frame(in: .named("tabs")) }
                        .onChange(of: g.frame(in: .named("tabs"))) { scrub.frames[t] = $0 }
                })
                .help(t.title)
                .accessibilityLabel(t.title)
            }
        }
        .highPriorityGesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .named("tabs"))
                .onChanged { g in
                    // Stay put while the pointer is still on the white capsule; it widens to
                    // show its name, so this keeps the choice from flickering as icons shift.
                    if distance(g.location.x, scrub.frames[vm.tab]) == 0 { return }
                    guard let t = tab(at: g.location.x, in: vm.headerTabs.left + vm.headerTabs.right), t != vm.tab else { return }
                    Haptic.dayScrolled()
                    select(t)
                }
        )
    }

    /// The tab whose slot is nearest the pointer, so sliding past either end keeps the last one.
    private func tab(at x: CGFloat, in visible: [NotchTab]) -> NotchTab? {
        visible.min { a, b in
            distance(x, scrub.frames[a]) < distance(x, scrub.frames[b])
        }
    }

    private func distance(_ x: CGFloat, _ r: CGRect?) -> CGFloat {
        guard let r else { return .infinity }
        if x < r.minX { return r.minX - x }
        if x > r.maxX { return x - r.maxX }
        return 0
    }

    private func select(_ t: NotchTab) {
        withAnimation(Motion.page) {
            vm.tab = t
            if vm.command.isOpen { vm.command.close(); vm.releaseKeyboard() }
            if let c = vm.convert, !c.isWorking { vm.convert = nil }
        }
        if t == .calendar { vm.calendarOpened() }
    }
}

/// Tab slot frames, kept without redrawing.
final class TabScrub: ObservableObject {
    var frames: [NotchTab: CGRect] = [:]
}
