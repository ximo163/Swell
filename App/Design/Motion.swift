import AppKit
import SwiftUI

/// 动画，由当前主题给出。下面这段说的是溪流主题：
///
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

    private static var moves: Moves { Themes.current.moves }

    /// 用户在设置里关掉了动画，或者系统打开了“减弱动态效果”。弹性、余振、水波这些都先看它。
    static var isStill: Bool { !Themes.shared.animates || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// 手指按下：跟手，不能让人等。
    static var press: Animation { moves.press }
    /// 松手后回到原来的高度。
    static var rise: Animation { moves.rise }
    /// 松手后形状恢复。
    static var relax: Animation { moves.relax }
    /// 东西冒出来：横向和纵向。
    static var bubbleX: Animation { moves.bubbleX }
    static var bubbleY: Animation { moves.bubbleY }
    /// 滑块的前沿和后沿。
    static var leading: Animation { moves.leading }
    static var lagging: Animation { moves.lagging }
    /// 数量的升降。
    static var fill: Animation { moves.fill }
    /// 布局让位。
    static var layout: Animation { moves.layout }
    /// 变色之类，不该弹的。
    static var settle: Animation { moves.settle }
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
    /// 只有半个来回：鼓一下就回来。
    static let pop = Ring(duration: 0.42, frequency: 1.19, decay: 3)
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
    var ring = Ring.button
    /// 整个放大缩小，不压扁。
    var isUniform = false

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(squash, count) }
        set {
            squash = newValue.first
            count = newValue.second
        }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let value = squash + amount * ring(count)
        let origin = CGPoint(x: size.width * anchor.x, y: size.height * anchor.y)
        return ProjectionTransform(
            CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: 1 + value * 0.8, y: isUniform ? 1 + value * 0.8 : 1 - value)
                .translatedBy(x: -origin.x, y: -origin.y))
    }
}

extension View {
    /// 用户关掉了动画时，里面的一切都直接到位。每一棵界面树的最外面套一次。
    func followsMotionSetting() -> some View {
        transaction {
            guard !Themes.shared.animates else { return }
            $0.animation = nil
            $0.disablesAnimations = true
        }
    }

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
    private var still: Bool { Motion.isStill }

    func body(content: Content) -> some View {
        let style = Themes.current.moves.nudge
        let ring = style == .pop ? Ring.pop : Ring.button
        content.modifier(Jelly(squash: 0, count: count, amount: style == .pop ? abs(amount) : amount, anchor: anchor, ring: ring, isUniform: style == .pop))
            .onChange(of: trigger) {
                guard !still, style != .still else { return }
                withAnimation(ring.animation) { count += 1 }
            }
    }
}
