import SwiftUI

/// 全部动势都来自同一个模型：挂在弹簧上的重物，在水里来回几次后停下（欠阻尼简谐振动，振幅按指数衰减）。
///
/// 越重要的东西越重：重的动得慢、晃得久，轻的一碰就停。阻尼比都在 0.3–0.75 之间，
/// 低于 0.3 会显得轻浮，高于 0.75 就看不出弹性了。
enum Motion {
    /// 手指按下：几乎立刻压扁，不能让人等。
    static let press = Animation.easeOut(duration: 0.07)

    /// 松手后的回弹。mass 0.6 约 0.35 秒停稳，1.2 约 0.7 秒。
    static func release(mass: Double) -> Animation {
        .interpolatingSpring(mass: mass, stiffness: 360, damping: 7 + mass * 5)
    }

    /// 抽屉和卡片：冲过头一点点，再退回来。
    static let drawer = Animation.interpolatingSpring(mass: 1, stiffness: 210, damping: 21)
    /// 抽屉边缘和内容，比抽屉本体更软，所以会慢半拍跟上。
    static let trailing = Animation.interpolatingSpring(mass: 1, stiffness: 190, damping: 10)
    /// 选中项滑动。
    static let glide = Animation.interpolatingSpring(mass: 0.8, stiffness: 300, damping: 22)
    /// 悬停、变色之类的小变化。
    static let settle = Animation.smooth(duration: 0.2)
}

/// 果冻形变：压扁时变宽，拉长时变窄，体积大致不变。
/// 弹簧会让 `squash` 越过 0 变成负数，于是先扁后长，来回几次。
struct Jelly: GeometryEffect {
    var squash: CGFloat
    var anchor: UnitPoint = .center

    var animatableData: CGFloat {
        get { squash }
        set { squash = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard size.width > 0, size.height > 0 else { return ProjectionTransform() }
        // 横向的伸缩按高度算，免得很宽的按钮两端甩得太远。
        let x = 1 + squash * min(1, size.height * 1.5 / size.width)
        let y = 1 - squash * 0.85
        let origin = CGPoint(x: size.width * anchor.x, y: size.height * anchor.y)
        return ProjectionTransform(
            CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: x, y: y)
                .translatedBy(x: -origin.x, y: -origin.y))
    }
}

extension View {
    /// 每当 `trigger` 变化，就像被轻轻碰了一下。
    func nudge<T: Equatable>(_ trigger: T, amount: CGFloat = 0.12, anchor: UnitPoint = .center) -> some View {
        modifier(Nudge(trigger: trigger, amount: amount, anchor: anchor))
    }
}

private struct Nudge<T: Equatable>: ViewModifier {
    let trigger: T
    let amount: CGFloat
    let anchor: UnitPoint
    @State private var squash: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        content.modifier(Jelly(squash: squash, anchor: anchor)).onChange(of: trigger) {
            guard !still else { return }
            squash = amount
            withAnimation(Motion.release(mass: 1)) { squash = 0 }
        }
    }
}
