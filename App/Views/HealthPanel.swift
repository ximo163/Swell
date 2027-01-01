import SwellCore
import SwiftUI

struct HealthPanel: View {
    let monitor: HealthMonitor
    let water: Tint
    @State private var isPoured = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHeader(title: monitor.sample?.level.title ?? tr("健康状态")) {
                if let level = monitor.sample?.level, level > .calm {
                    Image(systemName: level.symbol).font(.system(size: 15, weight: .bold)).foregroundStyle(Palette.level(level))
                }
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("health.level")
            if let sample = monitor.sample {
                details(sample).padding(18)
                    // 面板先冒出来，水再倒进去。
                    .task {
                        try? await Task.sleep(for: .milliseconds(160))
                        isPoured = true
                    }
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
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 0) {
                gauge(sample, .cpu, sample.cores.map { tr("{0} 核", $0) } ?? "")
                Spacer()
                gauge(sample, .memory, amount(sample.memoryUsed, sample.memoryTotal, Format.memory))
                Spacer()
                gauge(sample, .disk, amount(sample.diskUsed, sample.diskTotal, Format.bytes))
            }
            Sparkline(values: monitor.cpuHistory).frame(height: 46)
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

    private func amount(_ used: Int64?, _ total: Int64?, _ format: (Int64) -> String) -> String {
        guard let used, let total else { return "" }
        return "\(format(used)) / \(format(total))"
    }

    /// 一只罐子一项，水位就是占用。
    private func gauge(_ sample: HealthSample, _ metric: HealthMetric, _ note: String) -> some View {
        let value = sample.value(of: metric)
        return VStack(spacing: 2) {
            Vessel(
                size: 84, paint: .init(water, level: sample.level(of: metric) ?? .calm), level: isPoured ? value ?? 0 : 0,
                beat: monitor.beat + (isPoured ? 1 : 0), strength: 0.5 + CGFloat(sample.cpu ?? 0) * 0.6)
            Text(Format.percent(value)).font(Typeface.figure(19, .heavy)).contentTransition(.numericText()).padding(.top, 7)
            Text(metric.title).font(Typeface.body(12, .semibold)).foregroundStyle(Palette.inkSoft)
            Text(note).font(Typeface.figure(10, .regular)).foregroundStyle(Palette.inkFaint).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(width: 100)
        .accessibilityElement(children: .combine)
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
    @Environment(\.water) private var water

    var body: some View {
        GeometryReader { proxy in
            let points = Self.points(values, proxy.size)
            ZStack(alignment: .topLeading) {
                Self.area(points, proxy.size).fill(water.colors.base.opacity(0.16))
                Rectangle().fill(Palette.hairline).frame(height: 1).offset(y: proxy.size.height - 1)
                Self.line(points).stroke(water.colors.base, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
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
        Circle().fill(water.colors.base).frame(width: 8, height: 8)
            .background { Circle().fill(Palette.card).padding(-2) }
            .offset(x: point.x - 4, y: point.y - 4)
        Text(Format.percent(value)).font(Typeface.figure(11))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background { Capsule().fill(Palette.card).shadow(color: .black.opacity(0.2), radius: 3, y: 1) }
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
