import AppKit
import SwellCore
import SwiftUI

/// 界面上的颜色，由当前主题给出。
enum Palette {
    private static var inks: Inks { Themes.current.inks }

    static var ink: Color { inks.ink }
    static var inkSoft: Color { inks.inkSoft }
    static var inkFaint: Color { Color(nsColor: inks.inkFaintNS) }
    static var hairline: Color { inks.hairline }
    static var canvas: Color { inks.canvas }
    static var card: Color { inks.card }
    static var face: Color { inks.face }
    static var well: Color { inks.well }
    static var calm: Color { inks.calm }
    static var busy: Color { inks.busy }
    static var strained: Color { inks.strained }
    static var onStatus: Color { inks.onStatus }
    // AppKit 的视图用这几份。
    static var inkNS: NSColor { inks.inkNS }
    static var inkFaintNS: NSColor { inks.inkFaintNS }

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

extension Tint {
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
}

enum Typeface {
    /// 名字和按钮。
    static func title(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font { Themes.current.titleFont(size, weight) }
    static func body(_ size: CGFloat = 13, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
    /// 数字：等宽，跳动时不左右晃。
    static func figure(_ size: CGFloat = 12, _ weight: Font.Weight = .semibold) -> Font { Themes.current.figureFont(size, weight) }
    static func code(_ size: CGFloat = 12) -> Font { .system(size: size, design: .monospaced) }
}
