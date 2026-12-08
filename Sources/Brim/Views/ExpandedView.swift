import SwiftUI

struct ExpandedView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var updates = UpdateChecker.shared

    var body: some View {
        VStack(spacing: 8) {
            header
            if vm.isDragging {
                Text("Drop it where you want it to go")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: NotchViewModel.tabBarHeight)
                DropZonesView(vm: vm)
            } else {
                tabBar
                Group {
                    switch vm.settings.isVisible(vm.tab) ? vm.tab : .home {
                    case .home: HomeView(vm: vm)
                    case .calendar: CalendarView(cal: vm.calendar)
                    case .clipboard: ClipboardView(clipboard: vm.clipboard)
                    case .shelf: ShelfView(shelf: vm.shelf, targeted: false)
                    case .ai: AIUsageView(ai: vm.ai)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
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
    }

    /// The strip beside the physical notch (menu-bar height): display only, no controls.
    private var header: some View {
        HStack(spacing: 0) {
            Text(Date.now, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.6))
            Spacer(minLength: vm.notchSize.width + 20)
            HStack(spacing: 10) {
                Text(Date.now, format: .dateTime.hour().minute())
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundColor(.white.opacity(0.6))
                BatteryBadge(battery: vm.battery)
            }
        }
        .padding(.top, 2)
        .frame(height: vm.headerHeight)
        .allowsHitTesting(false)
    }

    private var tabBar: some View {
        HStack(spacing: 6) {
            ForEach(NotchTab.allCases.filter { vm.settings.isVisible($0) }) { t in
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { vm.tab = t }
                    if t == .calendar { vm.calendar.reload() }
                } label: {
                    HStack(spacing: 5) {
                        Sym(name: t.symbol, size: 11, color: vm.tab == t ? .black : .white.opacity(0.75))
                        Text(t.title)
                    }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(vm.tab == t ? .black : .white.opacity(0.75))
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background(vm.tab == t ? Color.white : Color.white.opacity(0.1), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
            }
            Spacer(minLength: 0)
            if updates.availableVersion != nil || updates.state == .downloading || updates.state == .installing {
                Button { if updates.availableVersion != nil { updates.install() } } label: {
                    HStack(spacing: 5) {
                        Sym(name: "arrow.down.to.line", size: 11, color: .black)
                        Text(updatePillTitle)
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(Color.green, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .help("Install the update; Brim restarts when it's done")
            }
            Button { vm.openSettings() } label: {
                Sym(name: "gearshape.fill", size: 12, color: .white.opacity(0.7))
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(0.1), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle())
            .help("Settings")
        }
        .frame(height: NotchViewModel.tabBarHeight)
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
                Text("\(pct)%").font(.system(size: 11, weight: .semibold).monospacedDigit())
                Sym(name: symbol(pct), size: 13, weight: .regular,
                    color: battery.isCharging ? .green : (pct <= 20 ? .red : .white))
            }
        }
    }
    private func symbol(_ p: Int) -> String {
        if battery.isCharging { return "battery.100.bolt" }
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
        content
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
