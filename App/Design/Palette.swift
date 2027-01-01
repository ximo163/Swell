import AppKit
import SwellCore
import SwiftUI

/// 不随服务器变的颜色：文字、卡片、状态。
enum Palette {
    static let ink = dynamic(0x16202B, 0xEAF0F4)
    static let inkSoft = dynamic(0x4D5A68, 0xAAB7C2)
    static let inkFaint = Color(nsColor: inkFaintNS)
    static let hairline = ink.opacity(0.09)

    /// 卡片和弹出的面板。
    static let card = dynamic(0xFFFFFF, 0x1D2730)
    /// 普通按钮的顶面。
    static let face = dynamic(0xFFFFFF, 0x2E3B47)
    /// 凹下去的地方：输入框、分段选择的槽。
    static let well = ink.opacity(0.065)

    /// 只表示服务器状态，不拿来装饰。
    static let calm = dynamic(0x1E8560, 0x5CC79F)
    static let busy = dynamic(0xA8690A, 0xE5AE55)
    static let strained = dynamic(0xC2412D, 0xF07F68)
    static let strainedLip = dynamic(0x86281A, 0xA34A38)
    static let onStatus = dynamic(0xFFFFFF, 0x1E0F0A)

    // AppKit 的视图用这几份。
    static let inkNS = dynamicNS(0x16202B, 0xEAF0F4)
    static let inkFaintNS = dynamicNS(0x667280, 0x8C99A5)

    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color { Color(nsColor: dynamicNS(light, dark)) }

    static func dynamicNS(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            hex(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        }
    }

    static func hex(_ value: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    static func level(_ level: HealthLevel) -> Color {
        switch level {
        case .calm: calm
        case .busy: busy
        case .strained: strained
        }
    }
}

/// 一种水色的各级深浅。六种用同一组明度和彩度、只换色相（OKLCH），所以放在一起分量相同；
/// 白字在 `base` 上的对比度都不低于 4.5:1。
struct WaterColors {
    private let light: [UInt32]
    private let dark: [UInt32]
    private let onDark: UInt32
    /// 终端的深色底。
    let deep: UInt32

    init(light: [UInt32], dark: [UInt32], deep: UInt32, onDark: UInt32) {
        self.light = light
        self.dark = dark
        self.deep = deep
        self.onDark = onDark
    }

    private func pick(_ index: Int) -> Color { Palette.dynamic(light[index], dark[index]) }

    /// 顶面受光的一侧。
    var top: Color { pick(0) }
    var base: Color { pick(1) }
    /// 按钮的侧面，比顶面暗，厚度就是它显出来的。
    var lip: Color { pick(2) }
    /// 写在浅底上的字。
    var ink: Color { pick(3) }
    /// 窗口的底。
    var wash: Color { pick(4) }
    /// 窗口角落里晕开的颜色。
    var glow: Color { pick(5) }
    /// 普通按钮的侧面。
    var rim: Color { pick(6) }
    /// 写在 `base` 上的字。
    var on: Color { Palette.dynamic(0xFFFFFF, onDark) }

    var baseNS: NSColor { Palette.dynamicNS(light[1], dark[1]) }
    var inkNS: NSColor { Palette.dynamicNS(light[3], dark[3]) }
    /// 深色终端里的光标和选区。
    var caret: UInt32 { dark[1] }
    var selection: UInt32 { dark[5] }
    var caretLight: UInt32 { light[1] }
    var selectionLight: UInt32 { light[5] }
}

extension Tint {
    var colors: WaterColors {
        switch self {
        case .stream:
            WaterColors(
                light: [0x0C9A92, 0x04817A, 0x045651, 0x006963, 0xE2F5F2, 0x9DE8E1, 0x99C9C4],
                dark: [0x4FECE1, 0x00CFC4, 0x0B7C75, 0x55E0D6, 0x0F1817, 0x0E3E3A, 0x030908], deep: 0x0A1514, onDark: 0x001917)
        case .sky:
            WaterColors(
                light: [0x1289E7, 0x0172C5, 0x034C85, 0x065DA0, 0xE6F2FE, 0xBBDBFE, 0xA6C1DD],
                dark: [0xAFD5FE, 0x75BAFF, 0x226FB3, 0x9CCCFF, 0x12171C, 0x21374E, 0x05080C], deep: 0x0D131A, onDark: 0x011429)
        case .wisteria:
            WaterColors(
                light: [0x8F6CE0, 0x7A55C7, 0x513788, 0x6343A4, 0xF1EEFD, 0xDAD0FE, 0xBFB8DB],
                dark: [0xD4C8FD, 0xBAA3FE, 0x725AAE, 0xCBBCFD, 0x16151B, 0x37304C, 0x08070B], deep: 0x131119, onDark: 0x160E27)
        case .berry:
            WaterColors(
                light: [0xD4517E, 0xBA3868, 0x7F2245, 0x992A54, 0xFDEBEF, 0xFFC6D4, 0xDBB1BB],
                dark: [0xFEBCCD, 0xFF8AAD, 0xA64666, 0xFEACC2, 0x1B1416, 0x4B2A33, 0x0B0607], deep: 0x191012, onDark: 0x250812)
        case .ember:
            WaterColors(
                light: [0xD75A21, 0xB94605, 0x7E2D02, 0x993700, 0xFDECE6, 0xFFCAB5, 0xDBB4A5],
                dark: [0xFEC1A9, 0xFF9369, 0xA84D27, 0xFDB396, 0x1B1411, 0x4B2C20, 0x0B0604], deep: 0x19100D, onDark: 0x250A02)
        case .moss:
            WaterColors(
                light: [0x03A14A, 0x00873C, 0x065A27, 0x006E30, 0xE7F4E9, 0xB5E6BE, 0xA8C7AD],
                dark: [0x90E9A3, 0x64CF80, 0x218041, 0x8CDD9E, 0x121813, 0x223D27, 0x050905], deep: 0x0E150F, onDark: 0x011A07)
        }
    }

    var title: String {
        switch self {
        case .stream: tr("溪绿")
        case .sky: tr("天蓝")
        case .wisteria: tr("藤紫")
        case .berry: tr("莓红")
        case .ember: tr("橘橙")
        case .moss: tr("苔绿")
        }
    }
}

extension EnvironmentValues {
    /// 当前界面染成哪种水色。按钮、输入框、开关都从这里取。
    @Entry var water: Tint = .stream
}

/// 终端的颜色。16 色在深浅两种底上各选一套。
struct TerminalTheme: Equatable {
    var foreground: UInt32
    var background: UInt32
    var caret: UInt32
    var selection: UInt32
    var ansi: [UInt32]

    static func make(_ water: Tint, isDark: Bool) -> TerminalTheme {
        let colors = water.colors
        if isDark {
            return TerminalTheme(
                foreground: 0xDCE6EA, background: colors.deep, caret: colors.caret, selection: colors.selection,
                ansi: [
                    0x2A3640, 0xF07F68, 0x7CCB92, 0xE5B968, 0x7FB4E6, 0xCB9BD0, 0x58C7BC, 0xC3D0D6,
                    0x6B7985, 0xFF9C88, 0x97DDAB, 0xF3CD85, 0x9FC9F2, 0xDDB4E1, 0x7ADBD1, 0xF2F7F9,
                ])
        }
        return TerminalTheme(
            foreground: 0x16202B, background: 0xFFFFFF, caret: colors.caretLight, selection: colors.selectionLight,
            ansi: [
                0x16202B, 0xB83A28, 0x2B7D4F, 0x8F6200, 0x23659E, 0x8A4A8C, 0x0F7873, 0x5E6B77,
                0x4D5A68, 0xC2412D, 0x2A8C5E, 0xA0700A, 0x2F78B8, 0x9C5A9E, 0x1C918A, 0x39454F,
            ])
    }
}

enum Typeface {
    /// 名字和按钮：圆体、粗一档，和软糖一样的按钮才配得上。
    static func title(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
    static func body(_ size: CGFloat = 13, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
    /// 数字：等宽，跳动时不左右晃。
    static func figure(_ size: CGFloat = 12, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
    static func code(_ size: CGFloat = 12) -> Font { .system(size: size, design: .monospaced) }
}
