import SwellCore
import SwiftUI

struct HealthPanel: View {
    let monitor: HealthMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHeader(title: tr("健康状态")) { EmptyView() }
            if let sample = monitor.sample {
                details(sample).padding(18)
            } else {
                Text(message).foregroundStyle(Palette.inkSoft).fixedSize(horizontal: false, vertical: true).padding(18)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var message: String {
        if case .unavailable(let reason) = monitor.state { return reason }
        return tr("正在读取…")
    }

    private func details(_ sample: HealthSample) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Label {
                Text(sample.level.title).foregroundStyle(Palette.ink)
            } icon: {
                Image(systemName: sample.level.symbol).foregroundStyle(Palette.level(sample.level))
            }
            .font(Typeface.title(20))
            .accessibilityIdentifier("health.level")

            VStack(alignment: .leading, spacing: 8) {
                heading("CPU", Format.percent(sample.cpu), sample.cores.map { tr("{0} 核", $0) } ?? "")
                Sparkline(values: monitor.cpuHistory).frame(height: 44)
            }
            meter(sample, .memory, sample.memory, used: sample.memoryUsed, total: sample.memoryTotal, Format.memory)
            meter(sample, .disk, sample.disk, used: sample.diskUsed, total: sample.diskTotal, Format.bytes)

            Rectangle().fill(Palette.hairline).frame(height: 1)
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    fact(tr("延迟"), Format.latency(sample.latency))
                    fact(tr("负载"), sample.load.map { String(format: "%.2f", $0) } ?? "–")
                }
                if sample.received != nil {
                    GridRow {
                        fact(tr("下行"), Format.speed(sample.received))
                        fact(tr("上行"), Format.speed(sample.sent))
                    }
                }
                GridRow { fact(tr("已运行"), Format.duration(sample.uptime)).gridCellColumns(2) }
            }
        }
    }

    private func heading(_ title: String, _ value: String, _ note: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(Typeface.body(12)).foregroundStyle(Palette.inkSoft)
            Text(value).font(Typeface.figure(14, .semibold)).contentTransition(.numericText())
            Spacer()
            Text(note).font(Typeface.figure(11, .regular)).foregroundStyle(Palette.inkFaint)
        }
    }

    @ViewBuilder private func meter(
        _ sample: HealthSample, _ metric: HealthMetric, _ value: Double?, used: Int64?, total: Int64?, _ format: (Int64) -> String
    ) -> some View {
        if let value, let used, let total {
            let level = sample.level(of: metric) ?? .calm
            VStack(alignment: .leading, spacing: 7) {
                heading(metric.title, Format.percent(value), "\(format(used)) / \(format(total))")
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.level(level).opacity(0.18))
                        Capsule().fill(Palette.level(level)).frame(width: max(proxy.size.width * value, 6))
                    }
                }
                .frame(height: 6)
                .animation(Motion.trailing, value: value)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(title).font(Typeface.body(12)).foregroundStyle(Palette.inkSoft)
            Text(value).font(Typeface.figure(12)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 最近几分钟的 CPU。纵轴固定 0–100%，不同时刻可以直接比高低；悬停看某一刻的数值。
private struct Sparkline: View {
    let values: [Double]
    private static let capacity = 48
    @State private var pointer: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            let points = Self.points(values, proxy.size)
            ZStack(alignment: .topLeading) {
                Self.area(points, proxy.size).fill(Palette.accent.opacity(0.10))
                Rectangle().fill(Palette.hairline).frame(height: 1).offset(y: proxy.size.height - 1)
                Self.line(points).stroke(Palette.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if let pointer, let index = Self.nearest(pointer, points) {
                    marker(points[index], values[index], proxy.size)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let location) = phase { pointer = location.x } else { pointer = nil }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(tr("CPU 最近的变化"))
        .accessibilityValue(Format.percent(values.last))
    }

    @ViewBuilder private func marker(_ point: CGPoint, _ value: Double, _ size: CGSize) -> some View {
        Rectangle().fill(Palette.inkFaint.opacity(0.5)).frame(width: 1, height: size.height).offset(x: point.x)
        Circle().fill(Palette.accent).frame(width: 8, height: 8)
            .background { Circle().fill(Palette.stone).padding(-2) }
            .offset(x: point.x - 4, y: point.y - 4)
        Text(Format.percent(value)).font(Typeface.figure(11))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background { Capsule().fill(Palette.bank) }
            .offset(x: min(max(point.x - 18, 0), size.width - 40), y: -20)
    }

    private static func points(_ values: [Double], _ size: CGSize) -> [CGPoint] {
        let step = size.width / CGFloat(capacity - 1)
        let start = size.width - step * CGFloat(max(values.count - 1, 0))
        return values.enumerated().map { index, value in
            CGPoint(x: start + step * CGFloat(index), y: size.height * CGFloat(1 - value))
        }
    }

    private static func line(_ points: [CGPoint]) -> Path {
        Path { path in
            guard points.count > 1 else { return }
            path.addLines(points)
        }
    }

    private static func area(_ points: [CGPoint], _ size: CGSize) -> Path {
        Path { path in
            guard points.count > 1, let first = points.first, let last = points.last else { return }
            path.addLines([CGPoint(x: first.x, y: size.height)] + points + [CGPoint(x: last.x, y: size.height)])
        }
    }

    private static func nearest(_ x: CGFloat, _ points: [CGPoint]) -> Int? {
        points.indices.min { abs(points[$0].x - x) < abs(points[$1].x - x) }
    }
}
