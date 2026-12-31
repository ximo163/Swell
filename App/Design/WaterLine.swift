import SwellCore
import SwiftUI

/// 标题栏和终端之间的那条线。它就是水面：服务器的健康状态不另占地方，直接画在这条缝上。
///
/// 每次采样像投下一颗石子，波从右边的读数处荡开并衰减。
/// 平稳时一两秒就静下来；越忙，波越高、越不容易停；颜色跟着状态走。
/// 静止时不再重绘，不耗电。
struct WaterLine: View {
    let level: HealthLevel
    /// CPU 占用，0...1。
    let load: Double
    let beat: Int
    let color: Color

    @State private var droppedAt = Date.distantPast
    @State private var isMoving = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.controlActiveState) private var window

    static let height: CGFloat = 16
    private static let middle: CGFloat = 8

    private var peak: Double { 1.6 + 4.2 * min(max(load, 0), 1) }
    private var decay: Double { 0.7 + 2.6 * load * load }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 40, paused: !isMoving || still || window == .inactive)) { timeline in
            Canvas { context, size in
                let elapsed = still || !isMoving ? .infinity : timeline.date.timeIntervalSince(droppedAt)
                let surface = Self.surface(size, elapsed, peak: peak, decay: decay)
                var water = surface
                water.addLine(to: CGPoint(x: size.width, y: size.height))
                water.addLine(to: CGPoint(x: 0, y: size.height))
                water.closeSubpath()
                context.fill(water, with: .color(Palette.water))
                context.stroke(surface, with: .color(color.opacity(level == .calm ? 0.55 : 0.9)), lineWidth: 1.5)
            }
        }
        .frame(height: Self.height)
        .task(id: beat) {
            guard beat > 0, !still else { return }
            droppedAt = .now
            isMoving = true
            // 振幅衰减到看不见就停表；下一次采样会重新开始。
            try? await Task.sleep(for: .seconds(decay * 4 + 0.6))
            if !Task.isCancelled { isMoving = false }
        }
        .accessibilityHidden(true)
    }

    private static func surface(_ size: CGSize, _ elapsed: Double, peak: Double, decay: Double) -> Path {
        var path = Path()
        guard elapsed.isFinite, elapsed >= 0 else {
            path.move(to: CGPoint(x: 0, y: middle))
            path.addLine(to: CGPoint(x: size.width, y: middle))
            return path
        }
        let amplitude = peak * exp(-elapsed / decay)
        let source = size.width - 90
        // 波前向外走，走到的地方才开始动。
        let front = elapsed * 620
        var x: CGFloat = 0
        while x <= size.width + 4 {
            let distance = abs(Double(x - source))
            let arrived = 1 / (1 + exp((distance - front) / 28))
            let faded = exp(-distance / 900)
            // 两列频率不成比例的波叠在一起，看不出重复。
            let phase = distance * 0.052 - elapsed * 9
            let wave = sin(phase) * 0.72 + sin(phase * 0.43 + 1.3) * 0.38
            let point = CGPoint(x: x, y: middle + CGFloat(amplitude * arrived * faded * wave))
            if x == 0 { path.move(to: point) } else { path.addLine(to: point) }
            x += 4
        }
        return path
    }
}
