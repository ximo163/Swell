import SwellCore
import SwiftUI

/// 可以选的终端配色。第一种由当前主题给出，其余是大家熟悉的几套；原本和底色太近、看不见的个别颜色换成了相邻的灰。
struct TerminalScheme: Identifiable {
    let id: String
    let name: String
    let theme: (Tint) -> TerminalTheme

    static func all(isDark: Bool) -> [TerminalScheme] { isDark ? dark : light }

    /// 没选过或者不认识的编号，用第一种。
    static func theme(_ id: String, isDark: Bool, water: Tint) -> TerminalTheme {
        let schemes = all(isDark: isDark)
        return (schemes.first { $0.id == id } ?? schemes[0]).theme(water)
    }

    private init(_ id: String, _ name: String, _ theme: @escaping (Tint) -> TerminalTheme) {
        self.id = id
        self.name = name
        self.theme = theme
    }

    private init(_ id: String, _ name: String, fg: UInt32, bg: UInt32, caret: UInt32, selection: UInt32, _ ansi: [UInt32]) {
        self.init(id, name) { _ in
            TerminalTheme(foreground: fg, background: bg, caret: caret, selection: selection, ansi: ansi)
        }
    }

    private static var dark: [TerminalScheme] {
        [
            TerminalScheme("", tr("跟随主题")) { Themes.current.terminal($0, isDark: true) },
            TerminalScheme(
                "solarized-dark", "Solarized Dark", fg: 0x839496, bg: 0x002B36, caret: 0x93A1A1, selection: 0x274642,
                [
                    0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0xEEE8D5,
                    0x586E75, 0xCB4B16, 0x586E75, 0x657B83, 0x839496, 0x6C71C4, 0x93A1A1, 0xFDF6E3,
                ]),
            TerminalScheme(
                "dracula", "Dracula", fg: 0xF8F8F2, bg: 0x282A36, caret: 0xF8F8F2, selection: 0x44475A,
                [
                    0x21222C, 0xFF5555, 0x50FA7B, 0xF1FA8C, 0xBD93F9, 0xFF79C6, 0x8BE9FD, 0xF8F8F2,
                    0x6272A4, 0xFF6E6E, 0x69FF94, 0xFFFFA5, 0xD6ACFF, 0xFF92DF, 0xA4FFFF, 0xFFFFFF,
                ]),
            TerminalScheme(
                "nord", "Nord", fg: 0xD8DEE9, bg: 0x2E3440, caret: 0xD8DEE9, selection: 0x434C5E,
                [
                    0x3B4252, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x88C0D0, 0xE5E9F0,
                    0x4C566A, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x8FBCBB, 0xECEFF4,
                ]),
            TerminalScheme(
                "gruvbox-dark", "Gruvbox Dark", fg: 0xEBDBB2, bg: 0x282828, caret: 0xEBDBB2, selection: 0x504945,
                [
                    0x282828, 0xCC241D, 0x98971A, 0xD79921, 0x458588, 0xB16286, 0x689D6A, 0xA89984,
                    0x928374, 0xFB4934, 0xB8BB26, 0xFABD2F, 0x83A598, 0xD3869B, 0x8EC07C, 0xEBDBB2,
                ]),
        ]
    }

    private static var light: [TerminalScheme] {
        [
            TerminalScheme("", tr("跟随主题")) { Themes.current.terminal($0, isDark: false) },
            TerminalScheme(
                "solarized-light", "Solarized Light", fg: 0x657B83, bg: 0xFDF6E3, caret: 0x586E75, selection: 0xE6DFC8,
                [
                    0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0x93A1A1,
                    0x586E75, 0xCB4B16, 0x586E75, 0x657B83, 0x839496, 0x6C71C4, 0x93A1A1, 0x002B36,
                ]),
            TerminalScheme(
                "one-light", "One Light", fg: 0x383A42, bg: 0xFAFAFA, caret: 0x526FFF, selection: 0xDDDDE0,
                [
                    0x383A42, 0xE45649, 0x50A14F, 0xC18401, 0x4078F2, 0xA626A4, 0x0184BC, 0xA0A1A7,
                    0x696C77, 0xE45649, 0x50A14F, 0xC18401, 0x4078F2, 0xA626A4, 0x0184BC, 0x383A42,
                ]),
            TerminalScheme(
                "gruvbox-light", "Gruvbox Light", fg: 0x3C3836, bg: 0xFBF1C7, caret: 0x3C3836, selection: 0xD5C4A1,
                [
                    0x3C3836, 0xCC241D, 0x98971A, 0xD79921, 0x458588, 0xB16286, 0x689D6A, 0x7C6F64,
                    0x928374, 0x9D0006, 0x79740E, 0xB57614, 0x076678, 0x8F3F71, 0x427B58, 0x3C3836,
                ]),
        ]
    }
}

/// 设置里的小样：几个词就看得出底色、正文和主要的几种颜色。
struct TerminalSample: View {
    let theme: TerminalTheme

    var body: some View {
        HStack(spacing: 9) {
            Text(verbatim: "~ %").foregroundStyle(color(theme.ansi[6]))
            Text(verbatim: "ls").foregroundStyle(color(theme.foreground))
            Text(verbatim: "docs").foregroundStyle(color(theme.ansi[4]))
            Text(verbatim: "run.sh").foregroundStyle(color(theme.ansi[2]))
            Text(verbatim: "a.zip").foregroundStyle(color(theme.ansi[1]))
            Text(verbatim: "link").foregroundStyle(color(theme.ansi[5]))
            Spacer(minLength: 0)
        }
        .font(Typeface.code(12)).lineLimit(1)
        .padding(.horizontal, 12).frame(height: 32)
        .background { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(color(theme.background)) }
        .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.hairline) }
        .accessibilityHidden(true)
    }

    private func color(_ value: UInt32) -> Color { Color(nsColor: Palette.hex(value)) }
}
