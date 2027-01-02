import AppKit
import Observation
import SwellCore
import SwiftUI

/// 一个主题就是一整套界面：布局、控件、动势、图标、颜色都由它说了算，换主题等于换一个 App 的样子。
/// 连接、文件、端口转发这些内容各主题共用，在 `App/Views`。
///
/// 加一个主题：在 `App/Themes` 下建一个文件夹实现它，再登记到 `Themes.all`。
protocol Theme {
    /// 存进配置的编号，发布之后不能改。
    var id: String { get }
    var title: String { get }
    var summary: String { get }

    var inks: Inks { get }
    var moves: Moves { get }
    var corners: Corners { get }
    var signs: Signs { get }
    var files: FileLook { get }
    /// 编辑服务器时，选颜色那一行叫什么。
    var tintLabel: String { get }

    func titleFont(_ size: CGFloat, _ weight: Font.Weight) -> Font
    func figureFont(_ size: CGFloat, _ weight: Font.Weight) -> Font
    /// 这台服务器的颜色在界面上怎么用。
    func accent(_ tint: Tint) -> Accent
    /// “跟随主题”时终端的颜色。
    func terminal(_ tint: Tint, isDark: Bool) -> TerminalTheme

    /// 整个窗口：侧栏、标题栏、终端、面板怎么摆。
    @MainActor func shell() -> AnyView
    @MainActor func minWidth(_ library: ServerLibrary) -> CGFloat
    @MainActor func button(_ look: ThemeButton, _ button: Button<PrimitiveButtonStyleConfiguration.Label>) -> AnyView
    @MainActor func toggle(_ configuration: ToggleStyleConfiguration) -> AnyView
    @MainActor func segments(_ titles: [String], _ index: Binding<Int>) -> AnyView
    @MainActor func field(_ content: AnyView, _ font: Font, isFocused: Bool) -> AnyView
    /// 居中的卡片：编辑、确认、提问。
    @MainActor func card(width: CGFloat, onDismiss: @escaping () -> Void, _ content: AnyView) -> AnyView
    var cardTransition: AnyTransition { get }
    /// 选颜色用的一格，自己带按钮。
    @MainActor func swatch(_ tint: Tint, isSelected: Bool, action: @escaping () -> Void) -> AnyView
    /// 代表一台服务器的图形。`beat` 变一次表示又试了一次连接。
    @MainActor func badge(_ server: Server, _ session: Session, size: CGFloat, beat: Int) -> AnyView
    /// 健康面板里的三项。
    @MainActor func gauges(_ readings: [Reading], _ tint: Tint) -> AnyView
    /// 设置里的缩略图，撑满给它的地方。
    @MainActor func preview() -> AnyView
}

/// 现在用的是哪个主题。界面从这里读，换了立即重画。
@Observable
final class Themes: @unchecked Sendable {
    static let shared = Themes()
    /// 第一个是新用户看到的，也是编号不认识时的退路。
    static let all: [any Theme] = [MacTheme(), FluidTheme(), StreamTheme()]
    static var current: any Theme { shared.active }

    private(set) var active: any Theme = Themes.all[0]
    /// 用户有没有关掉动画。
    var animates = true

    func use(_ id: String) {
        guard active.id != id else { return }
        active = Self.all.first { $0.id == id } ?? Self.all[0]
    }
}

// MARK: - 一个主题要给出的东西

/// 文字、表面、状态的颜色。
struct Inks {
    var ink: Color
    var inkSoft: Color
    var inkNS: NSColor
    var inkFaintNS: NSColor
    var hairline: Color
    /// 窗口的底。
    var canvas: Color
    /// 卡片和弹出的面板。
    var card: Color
    /// 普通按钮的顶面。
    var face: Color
    /// 凹下去或者退后一层的地方：输入框、槽。
    var well: Color
    /// 只表示服务器状态，不拿来装饰。
    var calm: Color
    var busy: Color
    var strained: Color
    var onStatus: Color
}

/// 强调色的各级深浅。
struct Accent {
    var base: Color
    /// 顶面受光的一侧。
    var top: Color
    /// 侧面。
    var lip: Color
    /// 写在浅底上的字。
    var ink: Color
    var wash: Color
    var glow: Color
    var rim: Color
    /// 写在 `base` 上的字。
    var on: Color
    /// 开关型按钮开着时，上面的字。
    var lit: Color
    var baseNS: NSColor
    var inkNS: NSColor
}

/// 动画。名字说的是“什么东西在动”，怎么动由主题定。
struct Moves {
    enum Nudge {
        /// 不抖。
        case still
        /// 像果冻一样来回晃。
        case wobble
        /// 整个放大一下就回来。
        case pop
    }

    var press: Animation
    var rise: Animation
    var relax: Animation
    var bubbleX: Animation
    var bubbleY: Animation
    var leading: Animation
    var lagging: Animation
    var fill: Animation
    var layout: Animation
    var settle: Animation
    var nudge: Nudge
    /// 换深浅时也用圆形揭开，而不是直接换。
    var revealsLook = false
}

/// 圆角。
struct Corners {
    var row: CGFloat
    var tile: CGFloat
    var banner: CGFloat
    var stage: CGFloat
}

/// 图标。
struct Signs {
    var latency: String
    var calm: String
    var busy: String
    var strained: String
}

/// 文件列表一行的样子。
struct FileLook {
    var rowHeight: CGFloat
    /// 用系统的文件图标；否则是底下垫一块颜色的符号。
    var usesSystemIcons: Bool
    var tileRadius: CGFloat
    /// 大小和时间排在一行。
    var isOneLine: Bool
    var selectionRadius: CGFloat
    var selectionInset: CGFloat
}

/// 健康面板的一项读数。
struct Reading: Identifiable {
    var metric: HealthMetric
    var value: Double?
    var level: HealthLevel
    /// 用了多少、一共多少。
    var note: String
    var id: HealthMetric { metric }
}

enum Radius {
    static var row: CGFloat { Themes.current.corners.row }
    static var tile: CGFloat { Themes.current.corners.tile }
    static var banner: CGFloat { Themes.current.corners.banner }
    static var stage: CGFloat { Themes.current.corners.stage }
}

extension Tint {
    /// 按当前主题的用法给出这种颜色。
    var colors: Accent { Themes.current.accent(self) }
    /// 颜色本身，和主题无关：用来认出是哪台服务器。
    var pigment: Color { WaterColors.of(self).base }
    var onPigment: Color { WaterColors.of(self).on }
}
