import AppKit
import QuartzCore
import SwellCore
import SwiftTerm
import SwiftUI

/// 换主题的过场：先把旧样子拍下来盖在上面，换好之后从点的地方开一个圆洞，新样子从洞里露出来。
@MainActor
enum Reveal {
    /// 主窗口。
    fileprivate(set) static weak var window: NSWindow?

    static func use(_ id: String, in library: ServerLibrary) {
        guard Themes.current.id != id else { return }
        run {
            Themes.shared.use(id)
            library.setPreferences { $0.theme = id }
        }
    }

    /// `change` 里把界面换成新的。
    static func run(_ change: () -> Void) {
        // 连标题栏一起拍，左上角那三个按钮才不会在过场里消失。
        guard Themes.shared.animates, let window, window.isVisible, !window.isMiniaturized, let content = window.contentView?.superview ?? window.contentView,
            let picture = content.bitmapImageRepForCachingDisplay(in: content.bounds)
        else { return change() }
        content.cacheDisplay(in: content.bounds, to: picture)
        let cover = Cover(picture, over: window, content)
        window.addChildWindow(cover, ordered: .above)
        change()
        // 先让新界面排好再揭开。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { open(cover, from: cover.convertPoint(fromScreen: NSEvent.mouseLocation)) }
    }

    private static func open(_ cover: Cover, from point: CGPoint) {
        let layer = cover.picture, area = layer.bounds
        // 在设置窗口里点的时候，落点可能在主窗口外面。
        let center = CGPoint(x: min(max(point.x, area.minX), area.maxX), y: min(max(point.y, area.minY), area.maxY))
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            cover.parent?.removeChildWindow(cover)
            cover.orderOut(nil)
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = 0.2
            layer.opacity = 0
            layer.add(fade, forKey: "fade")
        } else {
            let reach = [CGPoint(x: area.minX, y: area.minY), CGPoint(x: area.maxX, y: area.minY), CGPoint(x: area.minX, y: area.maxY), CGPoint(x: area.maxX, y: area.maxY)]
                .map { hypot($0.x - center.x, $0.y - center.y) }.max() ?? 0
            func hole(_ radius: CGFloat) -> CGPath {
                let path = CGMutablePath()
                path.addRect(area)
                path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                return path
            }
            let mask = CAShapeLayer()
            mask.frame = area
            mask.fillRule = .evenOdd
            mask.path = hole(reach)
            layer.mask = mask
            let grow = CABasicAnimation(keyPath: "path")
            grow.fromValue = hole(1)
            grow.toValue = hole(reach)
            grow.duration = 0.6
            grow.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            mask.add(grow, forKey: "path")
        }
        CATransaction.commit()
    }

    /// 贴在主窗口上面的一张画，点击照常落到下面。
    /// 不能直接加进主窗口的内容里：那是 SwiftUI 管的，外来的视图不会显示出来。
    private final class Cover: NSWindow {
        let picture = CALayer()

        init(_ image: NSBitmapImageRep, over window: NSWindow, _ content: NSView) {
            super.init(contentRect: window.convertToScreen(content.convert(content.bounds, to: nil)), styleMask: .borderless, backing: .buffered, defer: false)
            isReleasedWhenClosed = false
            isOpaque = false
            backgroundColor = .clear
            hasShadow = false
            ignoresMouseEvents = true
            animationBehavior = .none
            picture.frame = CGRect(origin: .zero, size: frame.size)
            // 半透明的材质拍不下来，用底色垫上。
            window.effectiveAppearance.performAsCurrentDrawingAppearance { picture.backgroundColor = NSColor(Palette.canvas).cgColor }
            picture.cornerRadius = 12
            picture.masksToBounds = true
            // 终端的底色在图层上，也拍不下来，照着位置补一块。
            for terminal in Self.terminals(in: content) {
                let patch = CALayer()
                patch.frame = convertFromScreen(window.convertToScreen(terminal.convert(terminal.bounds, to: nil)))
                patch.backgroundColor = terminal.nativeBackgroundColor.cgColor
                picture.addSublayer(patch)
            }
            let drawn = CALayer()
            drawn.frame = picture.bounds
            drawn.contents = image.cgImage
            drawn.contentsGravity = .resize
            picture.addSublayer(drawn)
            contentView?.wantsLayer = true
            contentView?.layer?.addSublayer(picture)
        }

        private static func terminals(in view: NSView) -> [TerminalView] {
            (view as? TerminalView).map { [$0] } ?? view.subviews.flatMap { terminals(in: $0) }
        }
    }
}

/// 垫在主界面下面，记住它在哪个窗口里。
struct RevealAnchor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Anchor() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            Reveal.window = window
            // 窗口打开时，系统会把键盘给第一个输入框，也就是搜索框；先由这里接着。
            window.initialFirstResponder = self
        }
        override var acceptsFirstResponder: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
