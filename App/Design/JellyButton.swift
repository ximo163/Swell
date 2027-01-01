import SwellCore
import SwiftUI

/// 软糖一样的按钮：有顶面、有侧面，按下去真的会沉，同时往两边鼓；松手弹起来，晃几下才停。
///
/// 层次由厚度表示：
/// - `primary`：水色的顶面，一组里最该按的那个，也用来表示“开着”；
/// - `secondary`：素色的顶面；
/// - `quiet`：没有厚度，靠近才显出底色，用在行内的小操作。
struct JellyButton: ButtonStyle {
    enum Tier { case primary, secondary, quiet }
    enum Size {
        case small, medium, large
        var height: CGFloat { [30, 37, 54][index] }
        var depth: CGFloat { [3, 4, 6][index] }
        var padding: CGFloat { [10, 16, 36][index] }
        var font: CGFloat { [12.5, 13.5, 18][index] }
        private var index: Int { self == .small ? 0 : self == .medium ? 1 : 2 }
    }

    var tier: Tier = .secondary
    var size: Size = .medium
    var isDestructive = false
    /// 开关型按钮当前是开着的。
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        Surface(style: self, isPressed: configuration.isPressed, label: configuration.label)
    }

    private struct Surface<Label: View>: View {
        let style: JellyButton
        let isPressed: Bool
        let label: Label

        /// 顶面高度，1 是平时的厚度。
        @State private var raise: CGFloat = 1
        @State private var squash: CGFloat = 0
        @State private var count: CGFloat = 0
        /// 这一次余振的幅度：松手比碰到大得多。
        @State private var amount: CGFloat = 0
        @State private var isHovering = false
        @Environment(\.water) private var water
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var still

        private var isFilled: Bool { style.tier == .primary || style.isOn }
        private var depth: CGFloat { style.tier == .quiet && !style.isOn ? 0 : style.size.depth }

        private var foreground: Color {
            if isFilled { return style.isDestructive ? Palette.onStatus : water.colors.on }
            if style.isDestructive { return Palette.strained }
            return style.tier == .quiet && !isHovering ? Palette.inkSoft : Palette.ink
        }

        var body: some View {
            label
                .font(Typeface.title(style.size.font))
                .foregroundStyle(foreground)
                .lineLimit(1)
                .padding(.horizontal, style.size.padding)
                .frame(minWidth: style.size.height, minHeight: style.size.height)
                .modifier(CapFollower(raise: raise, squash: squash, count: count, amount: amount, depth: depth))
                .background {
                    JellyBody(
                        raise: raise, squash: squash, count: count, amount: amount, depth: depth,
                        radius: style.size.height * 0.42, top: top, face: face, side: side, isFlat: depth == 0, shine: isFilled)
                }
                .contentShape(RoundedRectangle(cornerRadius: style.size.height * 0.42))
                .saturation(isEnabled ? 1 : 0.4)
                .opacity(isEnabled ? 1 : 0.45)
                .onHover(perform: hover)
                .onChange(of: isPressed) { isPressed ? press() : release() }
        }

        private var top: Color {
            if isFilled { return style.isDestructive ? Palette.strained : water.colors.top }
            return face
        }
        private var face: Color {
            if isFilled { return style.isDestructive ? Palette.strained : water.colors.base }
            return style.tier == .quiet ? Palette.ink.opacity(isPressed ? 0.13 : isHovering ? 0.08 : 0) : Palette.face
        }
        private var side: Color {
            if isFilled { return style.isDestructive ? Palette.strainedLip : water.colors.lip }
            return water.colors.rim
        }

        private func hover(_ inside: Bool) {
            isHovering = inside
            guard isEnabled, !isPressed else { return }
            guard !still else { return }
            withAnimation(Motion.rise) { raise = inside ? 1.45 : 1 }
            if inside { ring(-0.05) }
        }

        private func press() {
            guard !still else {
                raise = 0.3
                return
            }
            withAnimation(Motion.press) {
                raise = 0.05
                squash = 0.17
            }
        }

        private func release() {
            guard !still else {
                raise = 1
                return
            }
            withAnimation(Motion.rise) { raise = isHovering ? 1.45 : 1 }
            withAnimation(Motion.relax) { squash = 0 }
            // 点得再快也看得到余振：它不依赖按住的时间。
            ring(-0.15)
        }

        private func ring(_ value: CGFloat) {
            amount = value
            withAnimation(Ring.button.animation) { count += 1 }
        }
    }
}

extension ButtonStyle where Self == JellyButton {
    static var primary: JellyButton { JellyButton(tier: .primary) }
    static var secondary: JellyButton { JellyButton() }
    static var quiet: JellyButton { JellyButton(tier: .quiet, size: .small) }
    static var small: JellyButton { JellyButton(size: .small) }
    static var destructive: JellyButton { JellyButton(tier: .primary, isDestructive: true) }
    static func toggle(_ isOn: Bool, size: JellyButton.Size = .medium) -> JellyButton { JellyButton(size: size, isOn: isOn) }
}

/// 字和图标坐在顶面上，跟着它起落，也跟着被压扁。
private struct CapFollower: GeometryEffect {
    var raise: CGFloat
    var squash: CGFloat
    var count: CGFloat
    var amount: CGFloat
    let depth: CGFloat

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(raise, AnimatablePair(squash, count)) }
        set {
            raise = newValue.first
            squash = newValue.second.first
            count = newValue.second.second
        }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let value = squash + amount * Ring.button(count)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let shift = depth / 2 - raise * depth + value * size.height * 0.2
        return ProjectionTransform(
            CGAffineTransform(translationX: center.x, y: center.y + shift).scaledBy(x: 1 + value * 0.45, y: 1 - value * 0.55)
                .translatedBy(x: -center.x, y: -center.y))
    }
}

/// 按钮的身体：影子、侧面、顶面、上沿的一线高光。
private struct JellyBody: View, Animatable {
    var raise: CGFloat
    var squash: CGFloat
    var count: CGFloat
    var amount: CGFloat
    var depth: CGFloat
    var radius: CGFloat
    var top: Color
    var face: Color
    var side: Color
    var isFlat: Bool
    var shine: Bool

    /// 往外多画一圈，鼓出去的部分和影子才不会被裁掉。
    private static let margin: CGFloat = 24

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(raise, AnimatablePair(squash, count)) }
        set {
            raise = newValue.first
            squash = newValue.second.first
            count = newValue.second.second
        }
    }

    var body: some View {
        Canvas { context, canvas in
            let value = squash + amount * Ring.button(count)
            let box = CGRect(origin: .zero, size: canvas).insetBy(dx: Self.margin, dy: Self.margin)
            let height = box.height - depth
            // 横向的伸缩按高度算，免得很宽的按钮两端甩得太远。
            let spread = min(box.width, box.height * 1.3) * value * 0.42
            let drop = height * value * 0.42
            let cap = CGRect(
                x: box.minX - spread, y: box.minY + depth - raise * depth + drop, width: box.width + spread * 2, height: height - drop)
            let bulge = value * box.height * 0.38

            if !isFlat {
                let lip = CGRect(
                    x: box.minX - spread * 0.5, y: box.minY + depth + height * 0.3, width: box.width + spread, height: height * 0.7)
                var shadow = context
                shadow.addFilter(.blur(radius: 5))
                shadow.fill(
                    JellyShape.path(lip.offsetBy(dx: 0, dy: 4).insetBy(dx: 3, dy: 0), radius: radius, bulge: 0),
                    with: .color(.black.opacity(0.10 + 0.08 * min(max(raise, 0), 2))))
                context.fill(JellyShape.path(lip, radius: radius, bulge: bulge * 0.5), with: .color(side))
            }
            let shape = JellyShape.path(cap, radius: radius, bulge: bulge)
            context.fill(
                shape,
                with: .linearGradient(
                    Gradient(colors: [top, face]), startPoint: CGPoint(x: 0, y: cap.minY), endPoint: CGPoint(x: 0, y: cap.minY + cap.height * 0.55)))
            // 素色的顶面放在白卡片上，靠一圈细边认出轮廓。
            if !isFlat, !shine { context.stroke(shape, with: .color(side.opacity(0.75)), lineWidth: 1) }
            if shine {
                var line = Path()
                line.move(to: CGPoint(x: cap.minX + radius, y: cap.minY + 2.2))
                line.addLine(to: CGPoint(x: cap.maxX - radius, y: cap.minY + 2.2))
                context.stroke(line, with: .color(.white.opacity(0.5)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            }
        }
        .padding(-Self.margin)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 四条边都能鼓出或凹进的圆角矩形。压扁时两侧往外鼓、上下往里收，拉长时相反。
enum JellyShape {
    static func path(_ rect: CGRect, radius: CGFloat, bulge: CGFloat) -> Path {
        let r = min(radius, rect.width / 2, rect.height / 2)
        // 二次曲线的最高点只有控制点的一半，所以乘 2。
        let side = bulge * 2 * 0.9
        let flat = bulge * 2 * -0.55
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.minY), control: CGPoint(x: rect.midX, y: rect.minY - flat))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY - r), control: CGPoint(x: rect.maxX + side, y: rect.midY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.maxY), control: CGPoint(x: rect.midX, y: rect.maxY + flat))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY + r), control: CGPoint(x: rect.minX - side, y: rect.midY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
