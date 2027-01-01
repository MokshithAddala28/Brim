import SwiftUI
import UniformTypeIdentifiers

struct NotchRootView: View {
    @ObservedObject var vm: NotchViewModel

    var body: some View {
        let size = vm.isExpanded ? vm.expandedSize : vm.collapsedSize
        let shape = NotchShape(topRadius: vm.topRadius,
                               bottomRadius: vm.isExpanded ? NotchViewModel.outerRadius : vm.collapsedBottomRadius)
        VStack(spacing: 0) {
            // Height and width move on springs of their own: that's what makes it feel like a drop, not a box.
            Color.clear
                .frame(height: size.height)
                .animation(Motion.height(opening: vm.isExpanded), value: vm.isExpanded)
                .animation(Motion.island, value: size)
                .frame(width: size.width)
                // What's inside has its full size from the start and stays centred under the camera, while the outline grows over it.
                .overlay(alignment: .top) { inside }
                .clipShape(shape)
                .overlay { if vm.isDragging { shape.stroke(Color.white.opacity(0.35), lineWidth: 1.5).transition(.opacity) } }
                .background { shape.fill(Color.black).shadow(color: .black.opacity(vm.isExpanded ? 0.45 : 0), radius: 14, y: 6) }
                .padding(.top, vm.topGap)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // The innermost one that applies wins, so opening and closing come first.
        .animation(Motion.width(opening: vm.isExpanded), value: vm.isExpanded)
        .animation(Motion.island, value: vm.activity)
        .animation(Motion.island, value: size)
        .animation(Motion.island, value: vm.style)
        .animation(Motion.glow, value: vm.isDragging)
        .environment(\.colorScheme, .dark)
        .symbolRenderingMode(.monochrome)
        .foregroundColor(.white)
    }

    /// Each is timed from outside its transition, so turning back halfway picks up from where it is.
    private var inside: some View {
        ZStack(alignment: .top) {
            ZStack(alignment: .top) {
                if vm.isExpanded {
                    ExpandedView(vm: vm)
                        .frame(width: vm.expandedSize.width - 2 * max(0, vm.topRadius), height: vm.expandedSize.height, alignment: .top)
                        .transition(.melt(scale: 0.84, blur: 10, anchor: .top))
                }
            }
            .animation(vm.isExpanded ? Motion.height(opening: true).delay(0.03) : .easeOut(duration: 0.15), value: vm.isExpanded)
            ZStack(alignment: .top) {
                if !vm.isExpanded {
                    CollapsedView(vm: vm)
                        .frame(width: vm.collapsedSize.width - 2 * max(0, vm.topRadius), height: max(vm.closedHeight, vm.collapsedSize.height), alignment: .top)
                        .transition(.melt(scale: 0.9, blur: 5, anchor: .top))
                }
            }
            .animation(vm.isExpanded ? .easeOut(duration: 0.08) : Motion.island.delay(0.1), value: vm.isExpanded)
        }
        .fixedSize()
    }
}

// MARK: - Collapsed (live activities in the wings)

struct CollapsedView: View {
    @ObservedObject var vm: NotchViewModel

    var body: some View {
        VStack(spacing: 0) {
            wings
            if vm.lipHeight > 0 { NotchLip(vm: vm) }
        }
    }

    /// Which activity the wings show: a new one melts in, an update to the same one doesn't.
    private var face: String { vm.activity.map { "\($0)" } ?? "" }

    private var wings: some View {
        HStack(spacing: 0) {
            ZStack { leading.id(face).transition(.melt(scale: 0.3, blur: 5, shift: CGSize(width: 14, height: 0))) }
                .pops(on: vm.popup?.symbol)
                .frame(width: vm.wingWidth, alignment: .leading)
                .padding(.leading, 6)
            Spacer(minLength: 0)
            ZStack { trailing.id(face).transition(.melt(scale: 0.3, blur: 5, shift: CGSize(width: -14, height: 0))) }
                .frame(width: vm.wingWidth, alignment: .trailing)
                .padding(.trailing, 8)
        }
        .frame(height: vm.closedHeight)
    }

    @ViewBuilder private var leading: some View {
        if vm.petMood() != nil {
            // Brick acts out the live activity (dancing, focusing, cheering...) in place of its icon.
            NotchPet(vm: vm, system: vm.system, height: vm.petHeight)
        } else {
            activityIcon
        }
    }

    @ViewBuilder private var activityIcon: some View {
        switch vm.activity {
        case .music:
            ArtworkView(image: vm.nowPlaying.artwork, size: max(vm.closedHeight - 10, 18), radius: 6.5)
        case .timer:
            Sym(name: vm.pomodoro.phase.symbol, size: 12, color: vm.pomodoro.phase.color)
        case .countdown: Sym(name: "hourglass", size: 12, color: .countdown)
        case .stopwatch: Sym(name: "stopwatch", size: 12, color: .stopwatch)
        case .timerDone:
            Sym(name: "bell.fill", size: 13, color: (vm.pomodoro.justFinished ?? .focus).color)
                .symbolEffectBounce()
        case .popup:
            if let p = vm.popup { Sym(name: p.symbol, size: 13, color: p.kind == .volume ? .white : p.kind == .brightness ? .yellow : p.tint) }
        case .event:
            if let e = vm.nextEvent.current { Sym(name: e.link == nil ? "calendar" : "video.fill", size: 12, color: e.color) }
        case .charging:
            Sym(name: "bolt.fill", size: 13, color: .green)
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder private var trailing: some View {
        switch vm.activity {
        case .music:
            EqualizerBars(active: vm.nowPlaying.isPlaying).frame(width: EqualizerBars.Bars.size.width, height: EqualizerBars.Bars.size.height)
        case .timer:
            Text(TimeFormat.clock(vm.pomodoro.remaining))
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundColor(vm.pomodoro.phase.color)
                .rolls(TimeFormat.clock(vm.pomodoro.remaining))
        case .countdown: ticking(.countdown) { TimeFormat.clock(vm.countdown.remaining(at: $0)) }
        case .stopwatch: ticking(.stopwatch) { TimeFormat.song(vm.stopwatch.elapsed(at: $0)) }
        case .timerDone:
            Text(vm.pomodoro.justFinished == .focus ? "Break" : "Focus")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundColor((vm.pomodoro.justFinished ?? .focus).color)
        case .popup:
            if let p = vm.popup {
                if p.text.isEmpty {
                    Sym(name: "checkmark", size: 13, color: p.tint)
                } else {
                    Text(p.text)
                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundColor(p.tint).lineLimit(1).fixedSize()
                        .rolls(p.text)
                }
            }
        case .event:
            if let e = vm.nextEvent.current { ticking(e.color, every: 5) { NextEvent.countdown(to: e.start, at: $0) } }
        case .charging:
            Text("\(vm.battery.percent ?? 0)%")
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundColor(.green)
        case nil:
            EmptyView()
        }
    }
}

private func ticking(_ color: Color, every seconds: Double = 0.5, _ text: @escaping (Date) -> String) -> some View {
    TimelineView(.animation(minimumInterval: seconds)) { ctx in
        Text(text(ctx.date)).font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit()).foregroundColor(color).lineLimit(1).fixedSize()
            .rolls(text(ctx.date))
    }
}

struct ArtworkView: View {
    var image: NSImage?
    var size: CGFloat
    var radius: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [Color(white: 0.28), Color(white: 0.14)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Sym(name: "music.note", size: size * 0.42, color: .white.opacity(0.7))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

extension View {
    @ViewBuilder func symbolEffectBounce() -> some View {
        if #available(macOS 15.0, *) { self.symbolEffect(.bounce, options: .repeating) } else { self }
    }
}
