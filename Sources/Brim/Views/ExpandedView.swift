import SwiftUI

struct ExpandedView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var updates = UpdateChecker.shared

    /// Width of each side of the header, left and right of the camera.
    private var wingWidth: CGFloat { vm.headerWingWidth }

    var body: some View {
        VStack(spacing: 4) {
            header
            Group {
                if vm.isDragging {
                    DropZonesView(vm: vm)
                } else if let c = vm.convert {
                    ConvertView(session: c) { withAnimation(.easeInOut(duration: 0.18)) { vm.convert = nil } }
                } else {
                    switch vm.isVisible(vm.tab) ? vm.tab : .home {
                    case .home: HomeView(vm: vm)
                    case .calendar: CalendarView(cal: vm.calendar, compact: vm.panelSize == .small)
                    case .system: SystemView(system: vm.system, size: vm.panelSize)
                    case .sound: SoundView(audio: vm.audio, apps: vm.appVolumes, settings: vm.settings)
                    case .drives: DrivesView(drives: vm.drives)
                    case .clipboard: ClipboardView(clipboard: vm.clipboard)
                    case .shelf: ShelfView(shelf: vm.shelf, targeted: false)
                    case .ai: AIUsageView(ai: vm.ai)
                    }
                }
            }
            // minHeight 0: something taller than the page is cut off, never pushed over the tabs.
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            .frame(maxWidth: .infinity)
            .clipped()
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
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: vm.toast)
        .animation(.easeInOut(duration: 0.18), value: vm.isDragging)
        .animation(.easeInOut(duration: 0.18), value: vm.convert?.id)
    }

    /// The strip beside the camera, the same height as the menu bar notch, so the
    /// panel reads as the bar continuing down rather than a box under it.
    private var header: some View {
        HStack(spacing: 0) {
            Group {
                if vm.isDragging {
                    Text("Drop it where you want it to go")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.7))
                        .lineLimit(1)
                } else {
                    TabStrip(vm: vm, tabs: vm.headerTabs.left)
                }
            }
            .frame(width: wingWidth, alignment: .leading)
            Spacer(minLength: 0)
            Group {
                if vm.panelSize != .large {
                    splitStatus
                } else {
                    status
                }
            }
            .frame(width: wingWidth, alignment: .trailing)
        }
        .frame(height: vm.headerHeight)
    }

    /// Compact and Standard: the rest of the tabs, then the update button if one is waiting, then the gear.
    private var splitStatus: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            if !vm.isDragging { TabStrip(vm: vm, tabs: vm.headerTabs.right) }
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

    /// Display-only clock and battery, then the two controls.
    private var status: some View {
        HStack(spacing: 6) {
            if updates.availableVersion != nil || updates.state == .downloading || updates.state == .installing {
                Button { if updates.availableVersion != nil { updates.install() } } label: {
                    HStack(spacing: 4) {
                        Sym(name: "arrow.down.to.line", size: 10, color: .black)
                        Text(updatePillTitle).lineLimit(1).fixedSize()
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 9)
                    .frame(height: 20)
                    .background(Color.green, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .help(updates.availableVersion.map { "Install Brim \($0); Brim restarts when it's done" } ?? "Updating Brim")
            }
            if updates.availableVersion == nil && updates.state != .downloading && updates.state != .installing {
                Text(Date.now, format: .dateTime.hour().minute())
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundColor(.white.opacity(0.6))
                    .allowsHitTesting(false)
            }
            BatteryBadge(battery: vm.battery).allowsHitTesting(false)
            settingsButton
        }
    }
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
                .scaleEffect(configuration.isPressed ? 0.94 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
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

extension ExpandedView {
    var updatePillTitle: String {
        switch updates.state {
        case .available(let v): return "Update to \(v)"
        case .downloading: return "Downloading…"
        case .installing: return "Installing…"
        default: return "Update"
        }
    }
}

struct BatteryBadge: View {
    @ObservedObject var battery: BatteryMonitor
    var body: some View {
        if let pct = battery.percent {
            HStack(spacing: 4) {
                Text("\(pct)%").font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                if battery.isPluggedIn || battery.isCharging {
                    // On the charger (charging, or holding at a limit): green battery with a white bolt.
                    Image(systemName: "battery.100.bolt")
                        .font(.system(size: 12, weight: .regular))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .green)
                        .help(battery.isCharging ? "Charging" : "Plugged in")
                } else {
                    Sym(name: symbol(pct), size: 12, weight: .regular, color: pct <= 20 ? .red : .white)
                }
            }
        }
    }
    private func symbol(_ p: Int) -> String {
        switch p {
        case 88...: return "battery.100"
        case 63...: return "battery.75"
        case 38...: return "battery.50"
        case 13...: return "battery.25"
        default: return "battery.0"
        }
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
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Sym(name: symbol, size: size)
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

    var body: some View {
        if let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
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
    @StateObject private var scrub = TabScrub()
    @Namespace private var ns

    var body: some View {
        let visible = tabs
        let titles = vm.showsTabTitles
        HStack(spacing: 0) {
            ForEach(visible) { t in
                let selected = vm.tab == t
                Button { select(t) } label: {
                    HStack(spacing: 5) {
                        Sym(name: t.symbol, size: 11, color: selected ? .white : .white.opacity(0.55))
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
        .coordinateSpace(name: "tabs")
        .highPriorityGesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .named("tabs"))
                .onChanged { g in
                    // Stay put while the pointer is still on the white capsule; it widens to
                    // show its name, so this keeps the choice from flickering as icons shift.
                    if distance(g.location.x, scrub.frames[vm.tab]) == 0 { return }
                    guard let t = tab(at: g.location.x, in: visible), t != vm.tab else { return }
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
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            vm.tab = t
            if let c = vm.convert, !c.isWorking { vm.convert = nil }
        }
        if t == .calendar || t == .home { vm.calendar.reload() }
    }
}

/// Tab slot frames, kept without redrawing.
final class TabScrub: ObservableObject {
    var frames: [NotchTab: CGRect] = [:]
}
