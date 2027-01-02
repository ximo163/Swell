import SwellCore
import SwiftUI

/// 一只装着水的玻璃罐。水位表示多少，碰一下、或者有新数据进来，水就晃几下再静下来。
/// 侧栏的服务器、连接页、健康面板、选颜色，用的都是它。
struct Vessel: View {
    struct Paint {
        var top: Color
        var base: Color
        var ink: Color
        var on: Color

        init(_ water: Tint) {
            let colors = WaterColors.of(water)
            (top, base, ink, on) = (colors.top, colors.base, colors.ink, colors.on)
        }

        /// 某一项吃紧时，水变成状态的颜色。
        init(_ water: Tint, level: HealthLevel) {
            self.init(water)
            guard level > .calm else { return }
            let status = Palette.level(level)
            (top, base, ink, on) = (status, status, status, Palette.onStatus)
        }
    }

    var size: CGFloat
    var paint: Paint
    /// 水位，0...1。
    var level: Double
    var letter = ""
    var isSelected = false
    /// 变化一次，水晃一次。只用在用户的动作上；定时来的数据不要接到这里，否则水永远停不下来，一直占着 CPU。
    var beat = 0
    /// 晃得多厉害。
    var strength: CGFloat = 1

    /// 画出来的水位。
    @State private var shown: Double?
    @State private var count: CGFloat = 0
    @State private var amount: CGFloat = 0
    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.controlActiveState) private var window

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.34, style: .continuous)
        ZStack {
            shape.fill(Palette.card)
                .shadow(color: .black.opacity(0.16), radius: size * 0.07, y: size * 0.05)
            ZStack {
                paint.base.opacity(0.10)
                // 后面一层浪和前面反着晃，水就有了厚度。
                wave(mirrored: true).fill(paint.top.opacity(0.42))
                wave(mirrored: false).fill(LinearGradient(colors: [paint.top, paint.base], startPoint: .top, endPoint: .bottom))
                if !letter.isEmpty {
                    text.foregroundStyle(paint.ink)
                    // 没在水下的那部分字换成浅色，水面正好从字中间划过。
                    text.foregroundStyle(paint.on).mask { wave(mirrored: false) }
                }
            }
            .clipShape(shape)
            shape.strokeBorder(isSelected ? paint.base : Palette.hairline, lineWidth: isSelected ? max(2.5, size * 0.026) : 1.5)
            glint
        }
        .frame(width: size, height: size)
        .onChange(of: level) { _, level in
            // 差得不多就不动：数值每几秒都会抖一点，跟着抖就一直在重画。
            let change = abs(level - (shown ?? level))
            guard change >= 0.06 || shown == nil else { return }
            // 弹簧要两秒多才停，只给连上、断开这样的大变化；负载起落很快滑过去就停。
            withAnimation(still || window == .inactive ? nil : change > 0.25 ? Motion.fill : Motion.settle) { shown = level }
        }
        .onAppear { shown = level }
        .onChange(of: beat) { slosh(strength) }
        .onHover { inside in
            if inside, !isHovering { slosh(max(strength, 0.8)) }
            isHovering = inside
        }
        .accessibilityHidden(true)
    }

    /// 撑到和罐子一样大，遮罩的水面才和画出来的水面重合。
    private var text: some View { Text(letter).font(Typeface.title(size * 0.42, .heavy)).fixedSize().frame(width: size, height: size) }

    private func wave(mirrored: Bool) -> Wave { Wave(level: shown ?? level, count: count, amount: mirrored ? -amount : amount, lag: mirrored ? 0.9 : 0) }

    private var glint: some View {
        Path { path in
            path.move(to: CGPoint(x: size * 0.17, y: size * 0.37))
            path.addQuadCurve(to: CGPoint(x: size * 0.35, y: size * 0.16), control: CGPoint(x: size * 0.18, y: size * 0.18))
        }
        .stroke(.white.opacity(0.5), style: StrokeStyle(lineWidth: max(size * 0.045, 2), lineCap: .round))
    }

    private func slosh(_ strength: CGFloat) {
        // 窗口不在前面时水是静的，不白费电。
        guard !still, window != .inactive else { return }
        amount = 0.13 * strength
        withAnimation(Ring.tilt.animation) { count += 1 }
    }
}

/// 水面以下的部分。水面是两种晃动叠在一起：整体倾斜，和中间鼓起。
private struct Wave: Shape {
    var level: Double
    var count: CGFloat
    let amount: CGFloat
    let lag: Double

    var animatableData: AnimatablePair<Double, CGFloat> {
        get { AnimatablePair(level, count) }
        set {
            level = newValue.first
            count = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let tilt = amount * Ring.tilt(count)
        let heave = amount * 0.6 * Ring.heave(count)
        var path = Path()
        let steps = 20
        for step in 0...steps {
            let u = Double(step) / Double(steps)
            let height = CGFloat(level) + tilt * CGFloat(cos(.pi * u + lag)) + heave * CGFloat(cos(2 * .pi * u + lag))
            let point = CGPoint(x: rect.minX + rect.width * CGFloat(u), y: rect.maxY - rect.height * height)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// 可以点的罐子：按下压扁，松手弹回来。
struct VesselButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Press(isPressed: configuration.isPressed, label: configuration.label) }

    private struct Press<Label: View>: View {
        let isPressed: Bool
        let label: Label
        @State private var squash: CGFloat = 0
        @State private var count: CGFloat = 0
        @State private var amount: CGFloat = 0
        @Environment(\.accessibilityReduceMotion) private var still

        var body: some View {
            label
                .contentShape(Rectangle())
                .modifier(Jelly(squash: squash, count: count, amount: amount, anchor: .bottom))
                .onHover { if $0 { ring(-0.05) } }
                .onChange(of: isPressed) {
                    guard !still else { return }
                    withAnimation(isPressed ? Motion.press : Motion.relax) { squash = isPressed ? 0.14 : 0 }
                    if !isPressed { ring(-0.11) }
                }
        }

        private func ring(_ value: CGFloat) {
            guard !still else { return }
            amount = value
            withAnimation(Ring.button.animation) { count += 1 }
        }
    }
}
