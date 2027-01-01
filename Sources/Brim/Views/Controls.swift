import SwiftUI

/// Round gauge with the percentage in the middle.
struct RingGauge: View {
    var value: Double?
    var color: Color
    var size: CGFloat
    var lineWidth: CGFloat { max(4, size * 0.09) }
    @StateObject private var arrival = Arrival()

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: lineWidth)
            Circle().trim(from: 0, to: max(0.001, arrival.here ? value ?? 0 : 0))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .opacity(value == nil ? 0 : 1)
                .animation(Motion.fill, value: value)
                .animation(Motion.fill, value: arrival.here)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(value.map { "\(Int(($0 * 100).rounded()))" } ?? "–")
                    .font(.system(size: size * 0.28, weight: .semibold, design: .rounded).monospacedDigit())
                    .rolls(value.map { Int(($0 * 100).rounded()) })
                if value != nil {
                    Text("%").font(.system(size: size * 0.15, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.55))
                }
            }
        }
        .frame(width: size, height: size)
        .onAppear { arrival.now() }
    }
}

/// A gauge with its name (and an optional detail line) underneath.
struct LabeledGauge: View {
    var title: String
    var value: Double?
    var color: Color
    var size: CGFloat
    var detail: String? = nil

    var body: some View {
        VStack(spacing: 3) {
            RingGauge(value: value, color: color, size: size)
            Text(title).font(.system(size: 10.5, weight: .semibold)).foregroundColor(.white.opacity(0.75))
            if let detail {
                Text(detail).font(.system(size: 9.5, weight: .medium).monospacedDigit()).foregroundColor(.white.opacity(0.45))
                    .lineLimit(1).fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value.map { "\(Int($0 * 100)) percent" } ?? "not available")
    }
}

/// Line graph of the last minute by time, newest on the right edge.
struct Sparkline: View {
    var samples: [Sample]
    var color: Color
    var window = SystemMonitor.window

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let newest = samples.last?.time ?? 0
            let pts = samples.map { s in
                CGPoint(x: w - CGFloat((newest - s.time) / window) * w,
                        y: h - CGFloat(min(1, max(0, s.value))) * (h - 2) - 1)
            }
            if pts.count > 1 {
                ZStack {
                    Path { p in
                        p.move(to: CGPoint(x: pts[0].x, y: h))
                        pts.forEach { p.addLine(to: $0) }
                        p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: h))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.28), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                    Path { p in
                        p.move(to: pts[0])
                        pts.dropFirst().forEach { p.addLine(to: $0) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}

/// Volume-style slider: a white bar that fills from the left. Click or drag anywhere on it.
struct LevelSlider: View {
    var value: Double
    var tint: Color = .white
    var enabled = true
    var onChange: (Double) -> Void
    @StateObject private var hover = HoverFlag()
    @StateObject private var hand = HoverFlag()

    var body: some View {
        GeometryReader { g in
            let w = max(1, g.size.width)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.16))
                Capsule().fill(tint.opacity(enabled ? 1 : 0.3))
                    .frame(width: max(6, w * CGFloat(min(1, max(0, value)))))
            }
            // Grows to meet the pointer, like the sliders in Control Center.
            .frame(height: hand.on ? 11 : hover.on ? 8 : 6)
            .animation(Motion.snap, value: hover.on)
            .animation(Motion.snap, value: hand.on)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                guard enabled else { return }
                if !hand.on { hand.on = true }
                onChange(Double(min(1, max(0, v.location.x / w))))
            }.onEnded { _ in hand.on = false })
        }
        .frame(height: 18)
        .pointerHover(hover)
        .accessibilityElement()
        .accessibilityValue("\(Int(value * 100)) percent")
        .accessibilityAdjustableAction { dir in
            guard enabled else { return }
            onChange(min(1, max(0, value + (dir == .increment ? 0.0625 : -0.0625))))
        }
    }
}

/// Small grey heading over a section.
struct SectionLabel: View {
    var text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.4)
            .foregroundColor(.white.opacity(0.45))
    }
}
