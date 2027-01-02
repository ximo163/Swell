import AppKit
import SwellCore
import SwiftUI

/// 流动：东西不会凭空出现或消失，只会从一个地方走到另一个地方。
///
/// 学的是 Telegram 的动画和交互，没有用它的配色、图标和素材：
/// - **同一个东西走过去**：头像从详情页走到标题栏，选中的底色在几行、几个按钮之间滑动；
/// - **方向有意义**：往下面那台切，新页面就从下面来；
/// - **手一碰就有反应**：按下立刻缩一点，松手弹回，中途改主意也接得上；
/// - **消失也要交代**：删掉的服务器化成碎屑散开，换深浅从按钮那里一圈圈揭开。
struct FluidTheme: Theme {
    let id = "fluid"
    var title: String { tr("流动") }
    var summary: String { tr("像聊天软件一样的列表。东西从一处滑到另一处，不会凭空出现和消失。") }

    private static let palette: Inks = {
        let ink = Palette.dynamic(0x17181A, 0xF2F2F4)
        return Inks(
            ink: ink, inkSoft: Palette.dynamic(0x5C6066, 0xA9ACB3), inkNS: Palette.dynamicNS(0x17181A, 0xF2F2F4),
            inkFaintNS: Palette.dynamicNS(0x6B7076, 0x8E9299), hairline: ink.opacity(0.08), canvas: Palette.dynamic(0xFFFFFF, 0x1A1B1E),
            card: Palette.dynamic(0xFFFFFF, 0x26272B), face: Palette.dynamic(0xF1F2F4, 0x303237), well: Palette.dynamic(0xF1F2F4, 0x303237),
            calm: Palette.dynamic(0x1B7F4B, 0x55CF8C), busy: Palette.dynamic(0xA06000, 0xF2B14C), strained: Palette.dynamic(0xCC3340, 0xFF7B83),
            onStatus: Palette.dynamic(0xFFFFFF, 0x1A1B1E))
    }()
    var inks: Inks { Self.palette }

    /// 快起慢停，几乎不冲过头；随时可以被下一个动作接走。
    static let glide = Animation.spring(response: 0.38, dampingFraction: 0.86)
    /// 小东西松手时弹一下。
    static let pop = Animation.spring(response: 0.3, dampingFraction: 0.58)
    private static let motion = Moves(
        press: .easeOut(duration: 0.1), rise: pop, relax: pop, bubbleX: glide, bubbleY: glide, leading: glide, lagging: glide,
        fill: .spring(response: 0.6, dampingFraction: 0.85), layout: glide, settle: .easeOut(duration: 0.18), nudge: .pop, revealsLook: true)
    var moves: Moves { Self.motion }

    let corners = Corners(row: 14, tile: 10, banner: 20, stage: 0)
    let signs = Signs(latency: "bolt.horizontal.fill", calm: "circle", busy: "circle.lefthalf.filled", strained: "circle.fill")
    let files = FileLook(rowHeight: 46, usesSystemIcons: false, tileRadius: 14, isOneLine: false, selectionRadius: 12, selectionInset: 8)
    var tintLabel: String { tr("颜色") }

    func titleFont(_ size: CGFloat, _ weight: Font.Weight) -> Font { .system(size: size, weight: weight == .heavy ? .bold : weight == .bold ? .semibold : weight) }
    func figureFont(_ size: CGFloat, _ weight: Font.Weight) -> Font { .system(size: size, weight: weight == .heavy ? .bold : weight == .bold ? .semibold : weight).monospacedDigit() }

    private static let accents = Dictionary(uniqueKeysWithValues: Tint.allCases.map { tint in
        let water = WaterColors.of(tint)
        return (
            tint,
            Accent(
                base: water.base, top: water.base, lip: water.lip, ink: water.ink, wash: palette.canvas, glow: .clear, rim: palette.hairline,
                on: water.on, lit: water.ink, baseNS: water.baseNS, inkNS: water.inkNS)
        )
    })
    func accent(_ tint: Tint) -> Accent { Self.accents[tint]! }

    func terminal(_ tint: Tint, isDark: Bool) -> TerminalTheme {
        var theme = TerminalTheme.stream(tint, isDark: isDark)
        // 底色和界面连成一片，不分块。
        theme.background = isDark ? 0x1A1B1E : 0xFFFFFF
        return theme
    }

    // MARK: 控件

    func shell() -> AnyView { AnyView(FluidShell()) }
    func minWidth(_ library: ServerLibrary) -> CGFloat { library.isListWide ? 900 : 760 }

    func button(_ look: ThemeButton, _ button: Button<PrimitiveButtonStyleConfiguration.Label>) -> AnyView {
        AnyView(button.buttonStyle(FluidButton(look: look)))
    }
    func toggle(_ configuration: ToggleStyleConfiguration) -> AnyView { AnyView(FluidSwitch(isOn: configuration.$isOn)) }
    func segments(_ titles: [String], _ index: Binding<Int>) -> AnyView { AnyView(FluidSegments(titles: titles, index: index)) }
    func field(_ content: AnyView, _ font: Font, isFocused: Bool) -> AnyView {
        AnyView(FluidField(content: content, font: font, isFocused: isFocused))
    }
    func card(width: CGFloat, onDismiss: @escaping () -> Void, _ content: AnyView) -> AnyView {
        AnyView(FluidSheet(width: width, onDismiss: onDismiss, content: content))
    }
    var cardTransition: AnyTransition {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? .opacity.animation(.easeOut(duration: 0.15))
            : .modifier(active: SheetSlide(away: 1), identity: SheetSlide(away: 0)).animation(.spring(response: 0.42, dampingFraction: 0.88))
    }

    func swatch(_ tint: Tint, isSelected: Bool, action: @escaping () -> Void) -> AnyView {
        AnyView(
            Button(action: action) {
                Circle().fill(tint.pigment).frame(width: 30, height: 30)
                    .padding(isSelected ? 4 : 0)
                    .overlay { Circle().strokeBorder(tint.pigment, lineWidth: isSelected ? 2 : 0) }
                    .frame(width: 38, height: 38)
                    .animation(Self.pop, value: isSelected)
            }
            .buttonStyle(FluidPress()))
    }

    func badge(_ server: Server, _ session: Session, size: CGFloat, beat: Int) -> AnyView {
        AnyView(FluidAvatar(server: server).frame(width: size, height: size).nudge(beat, amount: 0.12))
    }
    func gauges(_ readings: [Reading], _ tint: Tint) -> AnyView { AnyView(FluidGauges(readings: readings, tint: tint)) }
    func preview() -> AnyView { AnyView(FluidPreview()) }
}

extension ServerLibrary {
    /// 列表默认就是宽的，用户自己收窄过才窄。
    var isListWide: Bool { preferences.widensSidebar ?? true }
}

// MARK: - 按钮

/// 按下缩一点，松手弹回。给头像、列表行这些自己有样子的东西用。
struct FluidPress: ButtonStyle {
    var scale: CGFloat = 0.93

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).modifier(Press(isPressed: configuration.isPressed, scale: scale))
    }

    struct Press: ViewModifier {
        let isPressed: Bool
        let scale: CGFloat
        @Environment(\.accessibilityReduceMotion) private var still

        func body(content: Content) -> some View {
            content.scaleEffect(isPressed && !still ? scale : 1).opacity(isPressed ? 0.8 : 1)
                .animation(isPressed ? Motion.press : Motion.rise, value: isPressed)
        }
    }
}

private struct FluidButton: ButtonStyle {
    let look: ThemeButton

    func makeBody(configuration: Configuration) -> some View {
        Face(look: look, label: configuration.label).modifier(FluidPress.Press(isPressed: configuration.isPressed, scale: 0.94))
    }

    private struct Face<Label: View>: View {
        let look: ThemeButton
        let label: Label
        @State private var isHovering = false
        @Environment(\.water) private var water
        @Environment(\.isEnabled) private var isEnabled

        private var height: CGFloat { look.size == .small ? 28 : look.size == .large ? 48 : 36 }
        private var isQuiet: Bool { look.tier == .quiet }

        var body: some View {
            label.font(Typeface.title(look.size == .small ? 12.5 : look.size == .large ? 16 : 13.5))
                .foregroundStyle(ink).lineLimit(1)
                .padding(.horizontal, look.isIcon ? 0 : look.size == .small ? 12 : look.size == .large ? 34 : 16)
                .frame(minWidth: height, minHeight: height)
                .background { Capsule().fill(fill).brightness(isHovering && look.tier == .primary ? 0.05 : 0) }
                .contentShape(Capsule())
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { inside in withAnimation(Motion.settle) { isHovering = inside } }
        }

        private var ink: Color {
            if look.tier == .primary { return look.isDestructive ? Palette.onStatus : water.colors.on }
            if look.isDestructive { return Palette.strained }
            if look.isOn == true { return water.colors.lit }
            return isQuiet && !isHovering ? Palette.inkSoft : Palette.ink
        }

        private var fill: Color {
            if look.tier == .primary { return look.isDestructive ? Palette.strained : water.colors.base }
            if look.isOn == true { return water.colors.base.opacity(0.16) }
            if isQuiet || look.isOn == false { return Palette.ink.opacity(isHovering ? 0.07 : 0) }
            return Palette.ink.opacity(isHovering ? 0.11 : 0.065)
        }
    }
}

// MARK: - 开关、分段、输入框

/// 滑块按住时先变长，松手再滑过去。
private struct FluidSwitch: View {
    @Binding var isOn: Bool
    @Environment(\.water) private var water

    var body: some View {
        Button { withAnimation(Motion.layout) { isOn.toggle() } } label: { EmptyView() }
            .buttonStyle(Style(isOn: isOn, color: water.colors.base))
            .accessibilityAddTraits(.isToggle).accessibilityValue(isOn ? "1" : "0")
    }

    private struct Style: ButtonStyle {
        let isOn: Bool
        let color: Color

        func makeBody(configuration: Configuration) -> some View {
            Capsule().fill(isOn ? color : Palette.ink.opacity(0.2))
                .frame(width: 42, height: 25)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Capsule().fill(.white).shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                        .frame(width: configuration.isPressed ? 26 : 21, height: 21).padding(2)
                }
                .contentShape(Capsule())
                .animation(Motion.layout, value: isOn).animation(Motion.layout, value: configuration.isPressed)
        }
    }
}

/// 底下那块从一格滑到另一格。
private struct FluidSegments: View {
    let titles: [String]
    @Binding var index: Int
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            ForEach(titles.indices, id: \.self) { position in
                let isSelected = position == index
                Button { index = position } label: {
                    Text(titles[position]).font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Palette.ink : Palette.inkSoft).lineLimit(1)
                        .frame(maxWidth: .infinity).frame(height: 28)
                        .background {
                            if isSelected {
                                Capsule().fill(Palette.dynamic(0xFFFFFF, 0x4A4D54)).shadow(color: .black.opacity(0.14), radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "slider", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(FluidPress(scale: 0.96))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background { Capsule().fill(Palette.ink.opacity(0.075)) }
        .animation(Motion.layout, value: index)
    }
}

private struct FluidField: View {
    let content: AnyView
    let font: Font
    let isFocused: Bool
    @Environment(\.water) private var water

    var body: some View {
        content.textFieldStyle(.plain).font(font).foregroundStyle(Palette.ink)
            .padding(.horizontal, 12).frame(height: 36)
            .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.well) }
            // 光标进来，底下那条线从中间拉开。
            .overlay(alignment: .bottom) {
                Capsule().fill(water.colors.base).frame(height: 2).padding(.horizontal, 12).scaleEffect(x: isFocused ? 1 : 0).opacity(isFocused ? 1 : 0)
            }
            .animation(Motion.layout, value: isFocused)
    }
}

// MARK: - 卡片

/// 0 是停在原位，1 是完全在窗口外面。
private struct SheetSlide: ViewModifier, Animatable {
    var away: Double
    var animatableData: Double {
        get { away }
        set { away = newValue }
    }
    func body(content: Content) -> some View { content.environment(\.sheetAway, away) }
}

extension EnvironmentValues {
    @Entry var sheetAway: Double = 0
}

/// 从窗口底边推上来，关掉时原路退回去。后面同时变暗。
private struct FluidSheet: View {
    let width: CGFloat
    let onDismiss: () -> Void
    let content: AnyView
    @Environment(\.sheetAway) private var away

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                Color.black.opacity(0.34 * (1 - min(max(away, 0), 1))).contentShape(Rectangle()).onTapGesture {}
                content.frame(width: width)
                    .background {
                        RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Palette.card).shadow(color: .black.opacity(0.22), radius: 26, y: 8)
                    }
                    .geometryGroup()
                    .padding(16)
                    .offset(y: away * proxy.size.height)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}

// MARK: - 头像和读数

/// 圆头像。大小由外面给，字跟着缩放，所以能从大的一路变成小的。
struct FluidAvatar: View {
    let server: Server

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            Circle().fill(server.water.pigment.gradient)
                .overlay { Text(server.initial).font(.system(size: side * 0.44, weight: .semibold)).foregroundStyle(server.water.onPigment) }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// 三个圆环，打开时从零画到现在的数。
private struct FluidGauges: View {
    let readings: [Reading]
    let tint: Tint
    @State private var isDrawn = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(readings) { reading in
                let color = reading.level == .calm ? tint.colors.base : Palette.level(reading.level)
                VStack(spacing: 4) {
                    ZStack {
                        Circle().stroke(Palette.ink.opacity(0.08), lineWidth: 7)
                        Circle().trim(from: 0, to: isDrawn || still ? reading.value ?? 0 : 0)
                            .stroke(color, style: StrokeStyle(lineWidth: 7, lineCap: .round)).rotationEffect(.degrees(-90))
                        Text(Format.percent(reading.value)).font(Typeface.figure(16, .heavy))
                    }
                    .frame(width: 74, height: 74).padding(.bottom, 4)
                    Text(reading.metric.title).font(Typeface.body(12.5, .semibold))
                    Text(reading.note).font(Typeface.figure(10, .regular)).foregroundStyle(Palette.inkFaint).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .onAppear { withAnimation(Motion.fill) { isDrawn = true } }
    }
}

// MARK: - 缩略图

private struct FluidPreview: View {
    var body: some View {
        let ink = Palette.dynamic(0x17181A, 0xF2F2F4)
        let canvas = Palette.dynamic(0xFFFFFF, 0x1A1B1E)
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Capsule().fill(ink.opacity(0.08)).frame(height: 8).padding(4)
                ForEach([Tint.sky, .ember, .moss], id: \.self) { tint in
                    HStack(spacing: 5) {
                        Circle().fill(tint.pigment).frame(width: 14, height: 14)
                        VStack(alignment: .leading, spacing: 3) {
                            Capsule().fill(ink.opacity(0.6)).frame(width: 24, height: 3)
                            Capsule().fill(ink.opacity(0.25)).frame(width: 34, height: 3)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(4)
                    .background { if tint == .sky { RoundedRectangle(cornerRadius: 7).fill(tint.pigment.opacity(0.16)) } }
                }
                Spacer(minLength: 0)
            }
            .padding(5).frame(width: 70)
            Rectangle().fill(ink.opacity(0.08)).frame(width: 1)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Circle().fill(Tint.sky.pigment).frame(width: 12, height: 12)
                    Capsule().fill(ink.opacity(0.6)).frame(width: 20, height: 4)
                    Spacer(minLength: 0)
                    Capsule().fill(ink.opacity(0.08)).frame(width: 30, height: 10)
                        .overlay(alignment: .leading) { Capsule().fill(Tint.sky.pigment.opacity(0.45)).frame(width: 13, height: 10) }
                }
                PreviewLines(color: ink.opacity(0.4))
                Spacer(minLength: 0)
            }
            .padding(8)
        }
        .background { canvas }
    }
}
