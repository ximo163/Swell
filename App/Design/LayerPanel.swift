import AppKit
import QuartzCore
import SwiftUI

/// 面板的进场和退场，交给系统的图层去播。
///
/// SwiftUI 的过场每一帧都在主线程上重新排版、更新画面、判断鼠标停在哪，反复开关一个面板能占 40% 的 CPU。
/// 这里的面板只排版一次，位移、缩放、透明度按同样的曲线一次算好，由系统合成，播的时候 App 什么都不用做。
struct LayerPanel<Content: View>: NSViewRepresentable {
    /// 现在该显示哪一个；nil 是都不显示。换成另一个时，旧的退场、新的进场。
    let shown: AnyHashable?
    let motion: PanelMotion
    /// 停在哪个角，离边多远。
    var alignment = Alignment.topTrailing
    var insets = EdgeInsets()
    /// 滑出去的部分要不要裁掉。
    var clips = false
    @ViewBuilder let content: Content

    func makeNSView(context: Context) -> PanelStage { PanelStage() }

    func updateNSView(_ stage: PanelStage, context: Context) {
        stage.clipsToBounds = clips
        // 里面是另一棵界面树，外面的环境（服务器颜色、各种对象）要带进去。
        stage.update(shown, motion, alignment, insets) { AnyView(content.environment(\.self, context.environment)) }
    }
}

/// 面板在某一刻的样子：相对于停好的位置缩放多少、挪了多少、多透明。
struct PanelPose {
    var scaleX: CGFloat = 1
    var scaleY: CGFloat = 1
    var x: CGFloat = 0
    var y: CGFloat = 0
    var opacity: CGFloat = 1

    /// 绕着一个点缩放。
    static func scaled(_ x: CGFloat, _ y: CGFloat, around point: CGPoint, opacity: CGFloat = 0) -> PanelPose {
        PanelPose(scaleX: x, scaleY: y, x: point.x * (1 - x), y: point.y * (1 - y), opacity: opacity)
    }
}

/// 从 0 走到 1 的一条曲线，和 SwiftUI 里同名的动画是同一条。
struct PanelCurve {
    let duration: Double
    let value: (Double) -> Double

    static func spring(response: Double, dampingFraction: Double) -> PanelCurve { spring(frequency: 2 * .pi / response, ratio: dampingFraction) }
    /// 和 `Motion.spring` 的参数一样。
    static func spring(stiffness: Double, ratio: Double) -> PanelCurve { spring(frequency: stiffness.squareRoot(), ratio: ratio) }
    static func smooth(_ duration: Double) -> PanelCurve { spring(frequency: 2 * .pi / duration, ratio: 1) }
    static func easeOut(_ duration: Double) -> PanelCurve { PanelCurve(duration: duration) { 1 - (1 - $0 / duration) * (1 - $0 / duration) } }
    static func easeIn(_ duration: Double) -> PanelCurve { PanelCurve(duration: duration) { $0 / duration * ($0 / duration) } }

    private static func spring(frequency w: Double, ratio: Double) -> PanelCurve {
        // 剩不到千分之一就算停了。
        PanelCurve(duration: 7 / (ratio * w)) { t in
            guard ratio < 1 else { return 1 - exp(-w * t) * (1 + w * t) }
            let damped = w * (1 - ratio * ratio).squareRoot()
            return 1 - exp(-ratio * w * t) * (cos(damped * t) + ratio * w / damped * sin(damped * t))
        }
    }

    func at(_ time: Double) -> CGFloat { time >= duration ? 1 : CGFloat(value(time)) }
}

/// 一种进出场。坐标的原点在整块地方的左上角。
struct PanelMotion {
    struct Leg {
        /// 进场从哪里来，退场到哪里去。给的是面板停好时占的那一块；进场时还没排版，是空的。
        var pose: (CGRect) -> PanelPose
        var x: PanelCurve
        var y: PanelCurve
        var opacity: PanelCurve
    }
    var enter: Leg
    var leave: Leg

    /// 系统打开了“减弱动态效果”时：只有明暗。
    static let still = PanelMotion(
        enter: Leg(pose: { _ in PanelPose(opacity: 0) }, x: .easeOut(0.12), y: .easeOut(0.12), opacity: .easeOut(0.12)),
        leave: Leg(pose: { _ in PanelPose(opacity: 0) }, x: .easeOut(0.12), y: .easeOut(0.12), opacity: .easeOut(0.12)))
}

final class PanelStage: NSView {
    private final class Host: NSHostingView<AnyView> {
        /// 面板实际占的那一块。
        var area = CGRect.zero
    }

    private var current: (key: AnyHashable, host: Host, motion: PanelMotion)?

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// 空的地方让给下面的终端。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let host = current?.host, host.area.contains(convert(point, from: superview)) else { return nil }
        return super.hitTest(point)
    }

    func update(_ shown: AnyHashable?, _ motion: PanelMotion, _ alignment: Alignment, _ insets: EdgeInsets, _ content: () -> AnyView) {
        let motion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .still : motion
        if let old = current, old.key != shown {
            current = nil
            let leg = old.motion.leave
            play(old.host, from: pose(of: old.host), to: leg.pose(old.host.area), leg) { [weak host = old.host] in host?.removeFromSuperview() }
        }
        guard let shown else { return }
        if let host = current?.host {
            host.rootView = placed(content(), host, alignment, insets)
            current?.motion = motion
        } else {
            let host = Host(rootView: AnyView(EmptyView()))
            host.sizingOptions = []
            host.safeAreaRegions = []
            host.frame = bounds
            host.autoresizingMask = [.width, .height]
            host.wantsLayer = true
            host.rootView = placed(content(), host, alignment, insets)
            addSubview(host)
            current = (shown, host, motion)
            // 换服务器、换主题时面板本来就开着，跟着整页一起出现，不用再播一遍。
            if !bounds.isEmpty { play(host, from: motion.enter.pose(.zero), to: PanelPose(), motion.enter) {} }
        }
    }

    private func placed(_ content: AnyView, _ host: Host, _ alignment: Alignment, _ insets: EdgeInsets) -> AnyView {
        AnyView(
            content
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("panel.stage")) } action: { [weak host] in host?.area = $0 }
                .padding(insets)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                .coordinateSpace(.named("panel.stage"))
                .followsMotionSetting())
    }

    /// 屏幕上此刻的样子。进场到一半就关，从半路接着走。
    private func pose(of host: Host) -> PanelPose {
        guard let layer = host.layer, layer.animation(forKey: "transform") != nil, let seen = layer.presentation() else { return PanelPose() }
        let matrix = seen.transform
        return PanelPose(scaleX: matrix.m11, scaleY: matrix.m22, x: matrix.m41, y: matrix.m42, opacity: CGFloat(seen.opacity))
    }

    private func play(_ host: Host, from start: PanelPose, to end: PanelPose, _ leg: PanelMotion.Leg, done: @escaping () -> Void) {
        guard Themes.shared.animates, let layer = host.layer else { return done() }
        let duration = max(leg.x.duration, leg.y.duration, leg.opacity.duration)
        let steps = max(Int(duration * 120), 2)
        func mix(_ a: CGFloat, _ b: CGFloat, _ amount: CGFloat) -> CGFloat { a + (b - a) * amount }
        var transforms: [CATransform3D] = [], opacities: [CGFloat] = []
        for step in 0...steps {
            let time = duration * Double(step) / Double(steps)
            let x = leg.x.at(time), y = leg.y.at(time)
            var matrix = CATransform3DMakeScale(mix(start.scaleX, end.scaleX, x), mix(start.scaleY, end.scaleY, y), 1)
            matrix.m41 = mix(start.x, end.x, x)
            matrix.m42 = mix(start.y, end.y, y)
            transforms.append(matrix)
            opacities.append(min(max(mix(start.opacity, end.opacity, leg.opacity.at(time)), 0), 1))
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock(done)
        for (path, values) in [("transform", transforms as [Any]), ("opacity", opacities as [Any])] {
            let animation = CAKeyframeAnimation(keyPath: path)
            animation.values = values
            animation.duration = duration
            // 退场播完到真正拿掉之间，停在最后的样子。
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = end.opacity == 1
            layer.add(animation, forKey: path)
        }
        CATransaction.commit()
    }
}

/// 一圈读数。出现时从零画到现在的数，这一段也由系统的图层去播。
struct LayerRing: NSViewRepresentable {
    let value: Double
    let color: Color
    let track: Color
    let lineWidth: CGFloat
    let curve: PanelCurve

    func makeNSView(context: Context) -> RingView { RingView(curve) }

    func updateNSView(_ view: RingView, context: Context) {
        view.show(value, NSColor(color), NSColor(track), lineWidth, sweeps: !Motion.isStill)
    }
}

final class RingView: NSView {
    private let track = CAShapeLayer(), arc = CAShapeLayer()
    private let curve: PanelCurve
    private var colors: (arc: NSColor, track: NSColor)?
    private var value = 0.0
    private var hasSwept = false

    override var isFlipped: Bool { true }

    init(_ curve: PanelCurve) {
        self.curve = curve
        super.init(frame: .zero)
        wantsLayer = true
        for layer in [track, arc] {
            layer.fillColor = nil
            self.layer?.addSublayer(layer)
        }
        arc.lineCap = .round
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let path = CGMutablePath()
        // 从正上方开始，顺时针。
        path.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: bounds.width / 2, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: false)
        quietly { for layer in [track, arc] { layer.path = path } }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        quietly { for layer in [track, arc] { layer.contentsScale = scale } }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }

    func show(_ value: Double, _ color: NSColor, _ track: NSColor, _ width: CGFloat, sweeps: Bool) {
        if colors?.arc != color || colors?.track != track {
            colors = (color, track)
            paint()
        }
        guard value != self.value || arc.lineWidth != width else { return }
        self.value = value
        quietly {
            self.track.lineWidth = width
            arc.lineWidth = width
            arc.strokeEnd = value
            // 圆头的线在长度为零时会剩一个点。
            arc.isHidden = value <= 0
        }
        guard !hasSwept else { return }
        hasSwept = true
        guard sweeps else { return }
        let steps = Int(curve.duration * 120)
        let sweep = CAKeyframeAnimation(keyPath: "strokeEnd")
        sweep.values = (0...steps).map { min(Double(curve.at(curve.duration * Double($0) / Double(steps))) * value, 1) }
        sweep.duration = curve.duration
        arc.add(sweep, forKey: "sweep")
    }

    private func paint() {
        guard let colors else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            quietly {
                arc.strokeColor = colors.arc.cgColor
                track.strokeColor = colors.track.cgColor
            }
        }
    }

    private func quietly(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
