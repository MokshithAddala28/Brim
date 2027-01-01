import SwiftUI

extension Color {
    /// The notch is black and white with one colour: this blue, and its lighter shades where two have to be told apart.
    static let brim = Color(red: 0.04, green: 0.52, blue: 1)
    static let cpuGauge = brim
    static let gpuGauge = Color(red: 0.5, green: 0.8, blue: 1)
    static let memoryGauge = Color.white
}

/// The System tab: CPU, GPU and memory gauges, a graph of the last minute, and the keep-awake switch.
struct SystemView: View {
    @ObservedObject var system: SystemMonitor
    @ObservedObject var settings: Settings
    var size: Settings.PanelSize

    private var gauge: CGFloat {
        size == .small ? 54 : 58
    }

    var body: some View {
        HStack(spacing: 12) {
            gauges
            Hairline()
            graph
        }
    }

    private var gauges: some View {
        HStack(spacing: size == .small ? 12 : 16) {
            LabeledGauge(title: "CPU", value: system.cpu, color: .cpuGauge, size: gauge)
            LabeledGauge(title: "GPU", value: system.gpu, color: .gpuGauge, size: gauge)
            LabeledGauge(title: "Memory", value: system.memory, color: .memoryGauge, size: gauge,
                         detail: size == .small ? nil : "\(SystemMonitor.bytes(system.memoryUsed)) of \(SystemMonitor.bytes(system.memoryTotal))")
        }
        .padding(.horizontal, 4)
        .frame(maxHeight: .infinity)
    }

    private var graph: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                SectionLabel(text: "Last minute").lineLimit(1).fixedSize()
                Spacer(minLength: 0)
                legend("CPU", .cpuGauge)
                if system.gpu != nil { legend("GPU", .gpuGauge) }
            }
            ZStack {
                // Half-way line, so the height of the graph means something.
                GeometryReader { g in
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: g.size.height / 2))
                        p.addLine(to: CGPoint(x: g.size.width, y: g.size.height / 2))
                    }
                    .stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                Sparkline(samples: system.gpuHistory, color: .gpuGauge)
                Sparkline(samples: system.cpuHistory, color: .cpuGauge)
            }
            .background(RoundedRectangle(cornerRadius: NotchViewModel.innerRadius, style: .continuous)
                .fill(Color.white.opacity(0.04)))
            .clipShape(RoundedRectangle(cornerRadius: NotchViewModel.innerRadius, style: .continuous))
            if settings.showKeepAwake { keepAwake }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Drawn by hand: a system switch turns grey in the notch, because its window is never the active one.
    private var keepAwake: some View {
        let on = settings.keepAwake
        return Button { if on { settings.letSleep() } else { settings.stayAwake(for: nil) } } label: {
            HStack(spacing: 6) {
                Image(systemName: on ? "cup.and.saucer.fill" : "cup.and.saucer")
                    .font(.system(size: 10.5, weight: .semibold)).foregroundColor(on ? .gpuGauge : .white.opacity(0.6))
                Text(on ? "Awake" : "Keep Mac awake").font(.system(size: 11, weight: .semibold)).foregroundColor(.white.opacity(on ? 1 : 0.7))
                    .lineLimit(1).fixedSize()
                Spacer(minLength: 0)
                if on {
                    Button(awakeText) { nextAwakeTime() }
                        .buttonStyle(FilledPillStyle(color: .brim.opacity(0.28), textColor: .gpuGauge, small: true))
                        .help("How long: click to change").accessibilityLabel("Awake \(awakeText)")
                }
                Capsule().fill(on ? Color.brim : Color.white.opacity(0.18)).frame(width: 26, height: 15)
                    .overlay(alignment: on ? .trailing : .leading) { Circle().fill(Color.white).padding(2) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(Motion.snap, value: on)
        .help("Your Mac won't go to sleep by itself. The screen still can.")
        .accessibilityLabel("Keep Mac awake")
        .accessibilityValue(on ? "on" : "off")
    }

    private var awakeText: String {
        guard settings.awakeUntil > 0 else { return "always" }
        // "4:30": there's no room for AM or PM, and it's never more than a few hours away.
        return "till " + Date(timeIntervalSinceReferenceDate: settings.awakeUntil).formatted(date: .omitted, time: .shortened)
            .replacingOccurrences(of: "[^0-9]*[AP]M$", with: "", options: .regularExpression)
    }

    /// Always, 1 hour, 2 hours, 4 hours, and round again.
    private func nextAwakeTime() {
        let left = settings.awakeUntil - Date().timeIntervalSinceReferenceDate, hour = 3600.0
        settings.stayAwake(for: settings.awakeUntil == 0 ? hour : left <= hour ? 2 * hour : left <= 2 * hour ? 4 * hour : nil)
    }

    private func legend(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(name).font(.system(size: 9.5, weight: .semibold)).foregroundColor(.white.opacity(0.6))
                .lineLimit(1).fixedSize()
        }
    }
}

