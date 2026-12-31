import SwiftUI

/// 三级按钮。级别越高，浮得越高、分量越重、回弹越久。
///
/// - `primary`：一屏最多一个，要用户做的那件事。
/// - `secondary`：同样可行的其它选择。
/// - `quiet`：平时只有图标或文字，靠近才显出底色。
struct StreamButton: ButtonStyle {
    enum Tier { case primary, secondary, quiet }

    var tier: Tier = .secondary
    var isDestructive = false
    /// 开关型按钮当前是开着的。
    var isOn = false
    var isCompact = false

    func makeBody(configuration: Configuration) -> some View {
        Surface(style: self, isPressed: configuration.isPressed, label: configuration.label)
    }

    private struct Surface<Label: View>: View {
        let style: StreamButton
        let isPressed: Bool
        let label: Label

        @State private var isHovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var still

        private var mass: Double {
            switch style.tier {
            case .primary: 1.2
            case .secondary: 0.85
            case .quiet: 0.6
            }
        }
        private var depth: CGFloat {
            switch style.tier {
            case .primary: 0.13
            case .secondary: 0.11
            case .quiet: 0.16
            }
        }
        private var tint: Color { style.isDestructive ? Palette.strained : Palette.accent }
        private var radius: CGFloat { style.isCompact ? 8 : 10 }

        private var foreground: Color {
            switch style.tier {
            case .primary: Palette.onAccent
            case .secondary: style.isDestructive ? Palette.strained : Palette.ink
            case .quiet: style.isDestructive ? Palette.strained : style.isOn ? Palette.accent : isHovering ? Palette.ink : Palette.inkSoft
            }
        }

        var body: some View {
            label
                .font(Typeface.title(style.isCompact ? 12 : 13, style.tier == .primary ? .semibold : .medium))
                .foregroundStyle(foreground)
                .padding(.horizontal, style.isCompact ? 8 : 14)
                .frame(minWidth: style.isCompact ? 28 : 32, minHeight: style.isCompact ? 28 : 34)
                .background { background }
                .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .offset(y: lift)
                .modifier(Jelly(squash: isPressed && !still ? depth : 0))
                .animation(isPressed ? Motion.press : Motion.release(mass: mass), value: isPressed)
                .animation(Motion.settle, value: isHovering)
                .animation(Motion.settle, value: style.isOn)
                .opacity(isEnabled ? (still && isPressed ? 0.7 : 1) : 0.4)
                .onHover { isHovering = $0 }
        }

        /// 悬停时抬起一点，按下时落回台面。
        private var lift: CGFloat {
            guard style.tier != .quiet, isEnabled, !still else { return 0 }
            return isPressed ? 0.5 : isHovering ? -1 : 0
        }

        @ViewBuilder private var background: some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            switch style.tier {
            case .primary:
                shape
                    .fill(LinearGradient(
                        colors: style.isDestructive ? [tint.opacity(0.9), tint] : [Palette.accentLight, tint], startPoint: .top,
                        endPoint: .bottom))
                    // 上沿一线高光，像石头刚从水里捞出来。
                    .overlay {
                        shape.strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0)], startPoint: .top, endPoint: .center))
                    }
                    .shadow(color: Palette.shadow.opacity(0.22), radius: isPressed ? 0.5 : 1, y: isPressed ? 0.5 : 1)
                    .shadow(color: tint.opacity(isPressed ? 0.15 : isHovering ? 0.38 : 0.28), radius: isPressed ? 3 : isHovering ? 12 : 8, y: isPressed ? 1 : isHovering ? 6 : 4)
            case .secondary:
                shape
                    .fill(Palette.stone)
                    .overlay { if style.isOn { shape.fill(tint.opacity(0.12)) } }
                    .overlay { shape.strokeBorder(style.isOn ? tint.opacity(0.5) : Palette.hairline) }
                    .shadow(color: Palette.shadow.opacity(isPressed ? 0.04 : isHovering ? 0.14 : 0.08), radius: isPressed ? 1 : isHovering ? 5 : 3, y: isPressed ? 0 : isHovering ? 3 : 1.5)
            case .quiet:
                shape.fill(
                    style.isOn
                        ? tint.opacity(isHovering ? 0.18 : 0.13)
                        : (style.isDestructive ? tint : Palette.ink).opacity(isPressed ? 0.12 : isHovering ? 0.07 : 0))
            }
        }
    }
}

extension ButtonStyle where Self == StreamButton {
    static var primary: StreamButton { StreamButton(tier: .primary) }
    static var secondary: StreamButton { StreamButton(tier: .secondary) }
    static var quiet: StreamButton { StreamButton(tier: .quiet, isCompact: true) }
    static func quiet(isOn: Bool) -> StreamButton { StreamButton(tier: .quiet, isOn: isOn, isCompact: true) }
    static var destructive: StreamButton { StreamButton(tier: .primary, isDestructive: true) }
}
