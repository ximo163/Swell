import AppKit
import SwellCore
import SwiftUI

/// 原生：照 macOS 自带 App 的规矩来。控件全是系统的，颜色跟着系统的强调色，动画少而快。
/// 服务器的颜色只出现在它自己的图标上。
struct MacTheme: Theme {
    let id = "mac"
    var title: String { tr("原生") }
    var summary: String { tr("和系统自带的 App 一个样子：系统控件、边栏、检查器，几乎没有多余的动画。") }

    private static let palette = Inks(
        ink: Color(nsColor: .labelColor), inkSoft: Color(nsColor: .secondaryLabelColor), inkNS: .labelColor, inkFaintNS: .secondaryLabelColor,
        hairline: Color(nsColor: .separatorColor), canvas: Color(nsColor: .windowBackgroundColor), card: Palette.dynamic(0xF7F7F8, 0x2B2B2D),
        face: Color(nsColor: .controlColor), well: Color(nsColor: .quaternarySystemFill),
        // 系统的绿和黄写在白底上看不清，浅色时换成深一些的。
        calm: Palette.dynamic(0x1F7A34, 0x32D74B), busy: Palette.dynamic(0x945600, 0xFFB340), strained: Palette.dynamic(0xC9252D, 0xFF6961),
        onStatus: Palette.dynamic(0xFFFFFF, 0x1C1C1E))
    var inks: Inks { Self.palette }

    private static let motion = Moves(
        press: .easeOut(duration: 0.08), rise: .easeOut(duration: 0.15), relax: .easeOut(duration: 0.15), bubbleX: .smooth(duration: 0.2),
        bubbleY: .smooth(duration: 0.25), leading: .smooth(duration: 0.2), lagging: .smooth(duration: 0.2), fill: .smooth(duration: 0.3),
        layout: .smooth(duration: 0.25), settle: .easeOut(duration: 0.15), nudge: .still)
    var moves: Moves { Self.motion }

    let corners = Corners(row: 8, tile: 6, banner: 12, stage: 0)
    let signs = Signs(latency: "network", calm: "checkmark.circle", busy: "exclamationmark.circle", strained: "exclamationmark.octagon.fill")
    let files = FileLook(rowHeight: 26, usesSystemIcons: true, tileRadius: 0, isOneLine: true, selectionRadius: 5, selectionInset: 8)
    var tintLabel: String { tr("颜色") }

    /// 系统 App 的标题不大也不粗。
    func titleFont(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        .system(size: size >= 18 ? size * 0.82 : size, weight: weight == .heavy || weight == .bold ? .semibold : .medium)
    }
    func figureFont(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        .system(size: size, weight: weight == .heavy ? .semibold : weight == .bold ? .medium : weight).monospacedDigit()
    }

    private static let systemAccent: Accent = {
        let base = Color(nsColor: .controlAccentColor)
        return Accent(
            base: base, top: base, lip: base, ink: base, wash: Color(nsColor: .windowBackgroundColor), glow: .clear,
            rim: Color(nsColor: .separatorColor), on: .white, lit: base, baseNS: .controlAccentColor, inkNS: .controlAccentColor)
    }()
    func accent(_ tint: Tint) -> Accent { Self.systemAccent }

    func terminal(_ tint: Tint, isDark: Bool) -> TerminalTheme {
        isDark
            ? TerminalTheme(
                foreground: 0xDFDFE0, background: 0x1E1E1E, caret: 0xA0A0A5, selection: 0x3F638B,
                ansi: [
                    0x3A3A3C, 0xFF6961, 0x5BCB6B, 0xE8BE4A, 0x5AA9FF, 0xD58CF0, 0x58C4D8, 0xC7C7CC,
                    0x7C7C80, 0xFF857E, 0x7FDC8C, 0xF5D36E, 0x84C0FF, 0xE3A9F7, 0x83D9E8, 0xF5F5F7,
                ])
            : TerminalTheme(
                foreground: 0x1D1D1F, background: 0xFFFFFF, caret: 0x7F7F84, selection: 0xB3D7FF,
                ansi: [
                    0x1D1D1F, 0xC41E17, 0x1E7B34, 0x8A6100, 0x0A5FC4, 0x9A34B0, 0x0B7285, 0x6E6E73,
                    0x48484A, 0xD70015, 0x22863A, 0x9A5B00, 0x0066CC, 0xA03BB8, 0x0E7C8F, 0x3A3A3C,
                ])
    }

    // MARK: 控件

    func shell() -> AnyView { AnyView(MacShell()) }
    func minWidth(_ library: ServerLibrary) -> CGFloat { 760 }

    func button(_ look: ThemeButton, _ button: Button<PrimitiveButtonStyleConfiguration.Label>) -> AnyView {
        if let isOn = look.isOn { return AnyView(button.buttonStyle(MacToolButton(isOn: isOn, isSmall: look.size == .small))) }
        if look.isIcon || (look.tier == .quiet && !look.isDestructive) { return AnyView(button.buttonStyle(MacToolButton(isOn: false, isSmall: true))) }
        let size: ControlSize = look.size == .small ? .small : look.size == .large ? .large : .regular
        if look.tier == .primary {
            return AnyView(
                button.buttonStyle(.borderedProminent).controlSize(size).tint(look.isDestructive ? Color(nsColor: .systemRed) : nil)
                    .foregroundStyle(.white))
        }
        return AnyView(button.buttonStyle(.bordered).controlSize(size).tint(look.isDestructive ? Palette.strained : Palette.ink))
    }

    func toggle(_ configuration: ToggleStyleConfiguration) -> AnyView {
        AnyView(Toggle(configuration).toggleStyle(.switch).controlSize(.small).labelsHidden())
    }

    func segments(_ titles: [String], _ index: Binding<Int>) -> AnyView {
        AnyView(
            Picker("", selection: index) { ForEach(titles.indices, id: \.self) { Text(titles[$0]).tag($0) } }
                .pickerStyle(.segmented).labelsHidden())
    }

    func field(_ content: AnyView, _ font: Font, isFocused: Bool) -> AnyView {
        AnyView(MacField(content: content, font: font, isFocused: isFocused))
    }

    func card(width: CGFloat, onDismiss: @escaping () -> Void, _ content: AnyView) -> AnyView { AnyView(MacSheet(width: width, content: content)) }
    var cardTransition: AnyTransition { .opacity.animation(.easeOut(duration: 0.16)) }

    /// 和系统设置里选强调色一样的小圆点。
    func swatch(_ tint: Tint, isSelected: Bool, action: @escaping () -> Void) -> AnyView {
        AnyView(
            Button(action: action) {
                Circle().fill(tint.pigment).frame(width: 18, height: 18)
                    .overlay { if isSelected { Circle().fill(.white).frame(width: 7, height: 7) } }
                    .padding(3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain))
    }

    func badge(_ server: Server, _ session: Session, size: CGFloat, beat: Int) -> AnyView { AnyView(MacBadge(tint: server.water, size: size)) }
    func gauges(_ readings: [Reading], _ tint: Tint) -> AnyView { AnyView(MacGauges(readings: readings)) }
    func preview() -> AnyView { AnyView(MacPreview()) }
}

// MARK: - 零件

/// 照系统的样子画的输入框。光标在里面时输入框被收走，系统画的那圈焦点框会留在原处，所以自己画。
private struct MacField: View {
    let content: AnyView
    let font: Font
    let isFocused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        content.textFieldStyle(.plain).font(font)
            .padding(.horizontal, 8).frame(height: 28)
            .background { shape.fill(Color(nsColor: .textBackgroundColor)).overlay { shape.strokeBorder(Color(nsColor: .separatorColor)) } }
            .overlay {
                if isFocused { RoundedRectangle(cornerRadius: 9, style: .continuous).inset(by: -1).stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3).allowsHitTesting(false) }
            }
    }
}

/// 像系统设置里的那种小方块图标。
struct MacBadge: View {
    let tint: Tint
    let size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(tint.pigment.gradient)
            .frame(width: size, height: size)
            .overlay { Image(systemName: "server.rack").font(.system(size: size * 0.5, weight: .medium)).foregroundStyle(tint.onPigment) }
            .accessibilityHidden(true)
    }
}

/// 点了没有任何变化。
struct MacStill: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// 工具栏按钮：平时只有图标，碰到才显出底色，开着时底色留着。
struct MacToolButton: ButtonStyle {
    var isOn: Bool
    var isSmall = false

    func makeBody(configuration: Configuration) -> some View { Face(isOn: isOn, isSmall: isSmall, isPressed: configuration.isPressed, label: configuration.label) }

    private struct Face<Label: View>: View {
        let isOn: Bool
        let isSmall: Bool
        let isPressed: Bool
        let label: Label
        @State private var isHovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            label.font(.system(size: isSmall ? 12 : 13, weight: .regular)).lineLimit(1)
                .foregroundStyle(isOn ? Color(nsColor: .controlAccentColor) : Palette.ink)
                .padding(.horizontal, isSmall ? 6 : 8)
                .frame(minWidth: isSmall ? 24 : 30, minHeight: isSmall ? 22 : 28)
                .background {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Palette.ink.opacity(isPressed ? 0.16 : isOn ? 0.11 : isHovering && isEnabled ? 0.07 : 0))
                }
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { isHovering = $0 }
        }
    }
}

/// 系统的对话框：压暗后面，自己很快地浮出来。
private struct MacSheet: View {
    let width: CGFloat
    let content: AnyView
    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        ZStack {
            Color.black.opacity(0.22).contentShape(Rectangle()).onTapGesture {}
            content.frame(width: width)
                .background {
                    shape.fill(Palette.card).overlay { shape.strokeBorder(Palette.hairline) }
                        .shadow(color: .black.opacity(0.35), radius: 28, y: 12)
                }
                .geometryGroup()
                .scaleEffect(isShown || still ? 1 : 0.96)
                .padding(20)
        }
        .onAppear { withAnimation(.smooth(duration: 0.18)) { isShown = true } }
    }
}

/// 三条容量条，和“关于本机”的储存空间一个读法。
private struct MacGauges: View {
    let readings: [Reading]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(readings) { reading in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(reading.metric.title).font(Typeface.body(12.5, .medium))
                        Text(reading.note).font(Typeface.figure(11, .regular)).foregroundStyle(Palette.inkSoft)
                        Spacer(minLength: 4)
                        Text(Format.percent(reading.value)).font(Typeface.figure(13, .bold)).foregroundStyle(reading.level == .calm ? Palette.ink : Palette.level(reading.level))
                    }
                    GeometryReader { proxy in
                        Capsule().fill(Palette.well)
                        Capsule().fill(reading.level == .calm ? Color(nsColor: .controlAccentColor) : Palette.level(reading.level))
                            .frame(width: max(proxy.size.width * CGFloat(min(reading.value ?? 0, 1)), 4))
                    }
                    .frame(height: 6)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// 让背后的桌面透进来的系统材质。
struct MacMaterial: NSViewRepresentable {
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) { view.material = material }
}

private struct MacPreview: View {
    var body: some View {
        let ink = Palette.dynamic(0x1D1D1F, 0xF0F0F2)
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 3) { ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) { Circle().fill(Color(nsColor: Palette.hex($0))).frame(width: 5) } }
                    .frame(height: 8)
                ForEach([Tint.stream, .sky, .wisteria], id: \.self) { tint in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(tint.pigment).frame(width: 8, height: 8)
                        Capsule().fill(ink.opacity(0.45)).frame(width: 22, height: 3)
                    }
                    .padding(3)
                    .background { if tint == .stream { RoundedRectangle(cornerRadius: 3).fill(ink.opacity(0.12)) } }
                }
                Spacer(minLength: 0)
            }
            .padding(6).frame(width: 52, alignment: .leading)
            .background { Palette.dynamic(0xE6E7EA, 0x2C2C2F) }
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Capsule().fill(ink.opacity(0.7)).frame(width: 24, height: 4)
                    Spacer(minLength: 0)
                    ForEach(0..<3, id: \.self) { _ in Circle().strokeBorder(ink.opacity(0.5)).frame(width: 6, height: 6) }
                }
                .padding(.horizontal, 7).frame(height: 17)
                .background { Palette.dynamic(0xF6F6F7, 0x363639) }
                Palette.dynamic(0xFFFFFF, 0x1E1E1E)
                    .overlay(alignment: .topLeading) { PreviewLines(color: ink.opacity(0.5)).padding(7) }
            }
        }
    }
}
