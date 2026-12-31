import SwiftUI
import UniformTypeIdentifiers

let brimSpring = Animation.spring(response: 0.42, dampingFraction: 0.8)

struct NotchRootView: View {
    @ObservedObject var vm: NotchViewModel

    var body: some View {
        let size = vm.isExpanded ? vm.expandedSize : vm.collapsedSize
        let shape = NotchShape(topRadius: vm.topRadius,
                               bottomRadius: vm.isExpanded ? NotchViewModel.outerRadius : vm.collapsedBottomRadius)
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                shape
                    .fill(Color.black)
                    .shadow(color: .black.opacity(vm.isExpanded ? 0.45 : 0), radius: 14, y: 6)
                    .frame(width: size.width, height: size.height)
                ZStack(alignment: .top) {
                    if vm.isExpanded {
                        ExpandedView(vm: vm)
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .scale(scale: 0.92, anchor: .top)).animation(brimSpring.delay(0.05)),
                                removal: .opacity.animation(.easeOut(duration: 0.12))))
                    } else {
                        CollapsedView(vm: vm)
                            .transition(.opacity.animation(.easeInOut(duration: 0.18)))
                    }
                }
                .padding(.horizontal, max(0, vm.topRadius))
                // Sized here too: the slimmest styles are shorter than what they hold.
                .frame(width: size.width, height: size.height, alignment: .top)
                .clipShape(shape)
                if vm.isDragging {
                    shape.stroke(Color.white.opacity(0.35), lineWidth: 1.5)
                }
            }
            .frame(width: size.width, height: size.height)
            .padding(.top, vm.topGap)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(brimSpring, value: vm.isExpanded)
        .animation(brimSpring, value: vm.activity)
        .animation(brimSpring, value: vm.lipHeight)
        .animation(brimSpring, value: vm.style)
        .environment(\.colorScheme, .dark)
        .symbolRenderingMode(.monochrome)
        .foregroundColor(.white)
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

    private var wings: some View {
        HStack(spacing: 0) {
            leading
                .frame(width: vm.wingWidth, alignment: .leading)
                .padding(.leading, 6)
            Spacer(minLength: 0)
            trailing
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
            ArtworkView(image: vm.nowPlaying.artwork, size: max(vm.closedHeight - 10, 18), radius: 5)
        case .timer:
            Sym(name: vm.pomodoro.phase.symbol, size: 12, color: vm.pomodoro.phase.color)
        case .countdown: Sym(name: "hourglass", size: 12, color: .countdown)
        case .stopwatch: Sym(name: "stopwatch.fill", size: 12, color: .stopwatch)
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
            EqualizerBars(active: vm.nowPlaying.isPlaying)
        case .timer:
            Text(TimeFormat.clock(vm.pomodoro.remaining))
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundColor(vm.pomodoro.phase.color)
        case .countdown: ticking(.countdown) { TimeFormat.clock(vm.countdown.remaining(at: $0)) }
        case .stopwatch: ticking(.stopwatch) { TimeFormat.song(vm.stopwatch.elapsed(at: $0)) }
        case .timerDone:
            Text(vm.pomodoro.justFinished == .focus ? "Break" : "Focus")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundColor((vm.pomodoro.justFinished ?? .focus).color)
        case .popup:
            if let p = vm.popup {
                if p.text.isEmpty {
                    Sym(name: "checkmark.circle.fill", size: 13, color: p.tint)
                } else {
                    Text(p.text)
                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundColor(p.tint).lineLimit(1).fixedSize()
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
    }
}

struct EqualizerBars: View {
    var active: Bool
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.22)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    let h = active ? 4 + 9 * abs(sin(t * (2.1 + Double(i) * 0.7) + Double(i))) : 3
                    Capsule().fill(Color.white.opacity(0.9)).frame(width: 2.5, height: h)
                }
            }
            .frame(height: 14)
            .animation(.easeInOut(duration: 0.22), value: t)
        }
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
