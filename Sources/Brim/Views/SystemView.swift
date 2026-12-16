import SwiftUI

extension Color {
    static let cpuGauge = Color.orange
    static let gpuGauge = Color(red: 0.69, green: 0.45, blue: 1.0)
    static let memoryGauge = Color(red: 0.25, green: 0.75, blue: 1.0)
}

/// The System tab: CPU, GPU and memory gauges, and a graph of the last minute.
struct SystemView: View {
    @ObservedObject var system: SystemMonitor
    var size: Settings.PanelSize

    private var gauge: CGFloat {
        switch size {
        case .small: return 54
        case .medium: return 60
        case .large: return 92
        }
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
                SectionLabel(text: "Last minute")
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
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func legend(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(name).font(.system(size: 9.5, weight: .semibold)).foregroundColor(.white.opacity(0.6))
        }
    }
}

/// Small version for the Large Home page: three gauges side by side.
struct SystemMiniCard: View {
    @ObservedObject var system: SystemMonitor

    var body: some View {
        HStack(spacing: 14) {
            LabeledGauge(title: "CPU", value: system.cpu, color: .cpuGauge, size: 50)
            LabeledGauge(title: "GPU", value: system.gpu, color: .gpuGauge, size: 50)
            LabeledGauge(title: "Memory", value: system.memory, color: .memoryGauge, size: 50)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
