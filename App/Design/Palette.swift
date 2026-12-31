import AppKit
import SwiftUI

/// 全部颜色。换配色只改这个文件。
///
/// 一条溪：岸（窗口底）、水（终端）、石（浮在上面的面板）。
/// 青绿只用来表示“可以按”和“正在流动”；琥珀和朱红只留给需要注意的状态。
enum Palette {
    /// 窗口的底。
    static let bank = dynamic(0xE7EDEA, 0x101B1D)
    /// 终端所在的水面。
    static let water = dynamic(0xFBFCFB, 0x0B1416)
    /// 终端上方的标题栏，比岸亮、比水暗。
    static let shore = dynamic(0xF2F6F4, 0x152225)
    /// 浮起的面板和卡片。
    static let stone = dynamic(0xFFFFFF, 0x1B2A2E)

    static let ink = Color(nsColor: inkNS)
    static let inkSoft = dynamic(0x4C6164, 0xA3B7B6)
    static let inkFaint = Color(nsColor: inkFaintNS)
    static let hairline = ink.opacity(0.10)

    static let accent = Color(nsColor: accentNS)
    static let accentLight = dynamic(0x1C918A, 0x7ADBD1)
    static let onAccent = dynamic(0xFFFFFF, 0x06201F)

    static let calm = dynamic(0x2A8C6E, 0x5CC79F)
    static let busy = dynamic(0xA8690A, 0xE5AE55)
    static let strained = dynamic(0xC2412D, 0xF07F68)

    static let shadow = dynamic(0x16282B, 0x000000)

    // AppKit 的视图用这几份。
    static let inkNS = dynamicNS(0x16282B, 0xDDE9E7)
    static let inkFaintNS = dynamicNS(0x66797B, 0x81979A)
    static let accentNS = dynamicNS(0x0F7873, 0x58C7BC)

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
}

/// 终端的 16 色。和界面同一套色相，浅色底上单独加深过，保证看得清。
struct TerminalTheme: Equatable {
    var foreground: UInt32
    var background: UInt32
    var caret: UInt32
    var selection: UInt32
    var ansi: [UInt32]

    static let light = TerminalTheme(
        foreground: 0x16282B, background: 0xFBFCFB, caret: 0x0F7873, selection: 0xCFE6E1,
        ansi: [
            0x16282B, 0xB83A28, 0x2B7D4F, 0x8F6200, 0x23659E, 0x8A4A8C, 0x0F7873, 0x5E7173,
            0x4C6164, 0xC2412D, 0x2A8C5E, 0xA0700A, 0x2F78B8, 0x9C5A9E, 0x1C918A, 0x39504F,
        ])
    static let dark = TerminalTheme(
        foreground: 0xDDE9E7, background: 0x0B1416, caret: 0x58C7BC, selection: 0x24474A,
        ansi: [
            0x24363A, 0xF07F68, 0x7CCB92, 0xE5B968, 0x7FB4E6, 0xCB9BD0, 0x58C7BC, 0xC3D3D1,
            0x5F767A, 0xFF9C88, 0x97DDAB, 0xF3CD85, 0x9FC9F2, 0xDDB4E1, 0x7ADBD1, 0xF0F7F5,
        ])
}

enum Typeface {
    /// 名字和按钮：圆体，和软弹的动势是一路的。
    static func title(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
    static func body(_ size: CGFloat = 13, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
    /// 数字：等宽，跳动时不左右晃。
    static func figure(_ size: CGFloat = 12, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
    static func code(_ size: CGFloat = 12) -> Font { .system(size: size, design: .monospaced) }
}
