import SwiftUI

/// 液态玻璃卡片
struct GlassCard<Content: View>: View {
    let title: String
    let symbol: String
    var value: String? = nil
    var tint: Color = .accentColor
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .symbolRenderingMode(.hierarchical)
                Spacer(minLength: 8)
                if let value {
                    Text(value)
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(tint.opacity(0.08)), in: .rect(cornerRadius: 18))
    }
}

/// 固定容量的迷你曲线，最新值在最右侧
struct Sparkline: View {
    let series: [[Double]]
    let colors: [Color]
    var capacity: Int = 60
    var maxValue: Double? = nil
    var height: CGFloat = 34

    var body: some View {
        Canvas { ctx, size in
            let peak = maxValue ?? max(series.flatMap { $0 }.max() ?? 0, 1e-9)
            guard peak > 0 else { return }
            let step = size.width / CGFloat(max(capacity - 1, 1))
            for (idx, values) in series.enumerated() where values.count > 1 {
                let color = colors[idx % colors.count]
                var line = Path()
                let start = CGFloat(capacity - values.count) * step
                for (i, v) in values.enumerated() {
                    let x = start + CGFloat(i) * step
                    let y = size.height - CGFloat(min(v / peak, 1)) * (size.height - 2) - 1
                    if i == 0 { line.move(to: CGPoint(x: x, y: y)) } else { line.addLine(to: CGPoint(x: x, y: y)) }
                }
                var fill = line
                fill.addLine(to: CGPoint(x: size.width, y: size.height))
                fill.addLine(to: CGPoint(x: start, y: size.height))
                fill.closeSubpath()
                ctx.fill(fill, with: .linearGradient(
                    Gradient(colors: [color.opacity(0.30), color.opacity(0.0)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
        }
        .frame(height: height)
    }
}

/// 水平占用条
struct UsageBar: View {
    let value: Double
    var tint: Color = .accentColor

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(tint.gradient)
                    .frame(width: max(geo.size.width * CGFloat(min(max(value, 0), 1)), 4))
            }
        }
        .frame(height: 6)
        .animation(.smooth(duration: 0.4), value: value)
    }
}

/// 每核心占用小柱
struct CoreBars: View {
    let cores: [Double]

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(cores.indices, id: \.self) { i in
                ZStack(alignment: .bottom) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(Self.color(cores[i]).gradient)
                        .frame(height: max(22 * CGFloat(cores[i]), 2))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 22)
            }
        }
        .animation(.smooth(duration: 0.4), value: cores)
    }

    static func color(_ v: Double) -> Color {
        v > 0.85 ? .red : v > 0.6 ? .orange : .blue
    }
}

/// 两列小指标
struct StatRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.caption)
    }
}
