import SwiftUI

/// 全部动势都来自同一个模型：挂在弹簧上的重物，位移是 `A·e^(-ζωt)·sin(ωt)`，振幅按指数衰减。
///
/// 两种用法：
/// - **去一个新位置**（按下、滑动、弹出）用 `spring`，冲过头再回来；
/// - **原地抖一下**（松手、鼠标碰到、水被晃动）用 `Ring`，直接按上面的公式算，从静止开始，不会跳一下。
enum Motion {
    /// `ratio` 是阻尼比：0.2 左右像果冻，0.45 左右冲过头一次就停，1 不回弹。
    static func spring(_ stiffness: Double, ratio: Double) -> Animation {
        .interpolatingSpring(mass: 1, stiffness: stiffness, damping: 2 * ratio * stiffness.squareRoot())
    }

    /// 手指按下：跟手，不能让人等。
    static let press = spring(1400, ratio: 0.6)
    /// 松手后顶面弹回原来的高度。
    static let rise = spring(520, ratio: 0.24)
    /// 松手后形状恢复，比高度更软、晃得更久。
    static let relax = spring(380, ratio: 0.18)

    /// 面板从按钮里冒出来：横向先到，纵向软一点，晚半拍。
    static let bubbleX = spring(230, ratio: 0.46)
    static let bubbleY = spring(180, ratio: 0.40)
    /// 分段选择和开关的滑块：前沿快，后沿慢，中间就被拉长了。
    static let leading = spring(480, ratio: 0.48)
    static let lagging = spring(200, ratio: 0.46)
    /// 水位升降。
    static let fill = spring(70, ratio: 0.38)
    /// 布局让位。
    static let layout = spring(260, ratio: 0.72)
    /// 变色之类，不该弹的。
    static let settle = Animation.smooth(duration: 0.22)
}

/// 一次敲击之后的余振。状态里存一个计数，每敲一次加一，用匀速动画走完；小数部分就是时间。
/// 上一次还没停就又敲，时间会接着往前走，不会跳变。
struct Ring {
    /// 整段多长，秒。到结尾时振幅已衰减到看不见。
    var duration: Double
    /// 每秒来回几次。
    var frequency: Double
    /// 衰减快慢，即公式里的 ζω。
    var decay: Double

    static let button = Ring(duration: 1.0, frequency: 3.6, decay: 5.2)
    /// 水面左右晃的两种基本形状：整体倾斜，和中间鼓起。后者快一些，也停得早一些。
    static let tilt = Ring(duration: 2.8, frequency: 1.15, decay: 1.5)
    static let heave = Ring(duration: 2.8, frequency: 1.9, decay: 2.1)

    var animation: Animation { .linear(duration: duration) }

    func callAsFunction(_ count: CGFloat) -> CGFloat {
        let time = Double(count - count.rounded(.down)) * duration
        return CGFloat(exp(-decay * time) * sin(2 * .pi * frequency * time))
    }
}

/// 整个视图的果冻形变：压扁时变宽，拉长时变窄，体积看起来不变。
struct Jelly: GeometryEffect {
    var squash: CGFloat
    var count: CGFloat = 0
    var amount: CGFloat = 0
    var anchor: UnitPoint = .center

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(squash, count) }
        set {
            squash = newValue.first
            count = newValue.second
        }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let value = squash + amount * Ring.button(count)
        let origin = CGPoint(x: size.width * anchor.x, y: size.height * anchor.y)
        return ProjectionTransform(
            CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: 1 + value * 0.8, y: 1 - value)
                .translatedBy(x: -origin.x, y: -origin.y))
    }
}

extension View {
    /// 每当 `trigger` 变化，就像被弹了一下。
    func nudge<T: Equatable>(_ trigger: T, amount: CGFloat = 0.14, anchor: UnitPoint = .center) -> some View {
        modifier(Nudge(trigger: trigger, amount: amount, anchor: anchor))
    }
}

private struct Nudge<T: Equatable>: ViewModifier {
    let trigger: T
    let amount: CGFloat
    let anchor: UnitPoint
    @State private var count: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        content.modifier(Jelly(squash: 0, count: count, amount: amount, anchor: anchor)).onChange(of: trigger) {
            guard !still else { return }
            withAnimation(Ring.button.animation) { count += 1 }
        }
    }
}
