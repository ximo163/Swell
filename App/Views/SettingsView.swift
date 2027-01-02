import SwellCore
import SwiftUI

struct SettingsView: View {
    @Environment(Workspace.self) private var workspace
    @State private var choice = SettingsView.storedLanguage

    private static let key = "AppleLanguages"

    /// 用户为这个 App 单独选过的语言；没选过时为 nil，跟随系统。
    private static var storedLanguage: Language? {
        let own = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }
        return (own?[key] as? [String]).map(Language.preferred)
    }

    private var library: ServerLibrary { workspace.library }

    /// 改一项选项，立即存下。
    private func option<T>(_ path: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(get: { library.preferences[keyPath: path] }, set: { value in library.setPreferences { $0[keyPath: path] = value } })
    }

    var body: some View {
        TabView {
            general.tabItem { Label(tr("通用"), systemImage: "gearshape") }
            themes.tabItem { Label(tr("主题"), systemImage: "paintbrush") }
            terminal.tabItem { Label(tr("终端"), systemImage: "terminal") }
        }
        .frame(width: 540)
        .disabled(library.state != .ready)
        .onChange(of: choice) {
            if let choice {
                UserDefaults.standard.set([choice.rawValue], forKey: Self.key)
                Localization.shared.language = choice
            } else {
                UserDefaults.standard.removeObject(forKey: Self.key)
                Localization.shared.language = Language.preferred(Locale.preferredLanguages)
            }
        }
    }

    private var general: some View {
        Form {
            Section {
                Picker(tr("语言"), selection: $choice) {
                    Text(tr("跟随系统")).tag(Language?.none)
                    ForEach(Language.allCases) { Text($0.ownName).tag(Language?.some($0)) }
                }
                .accessibilityIdentifier("language")
                Picker(tr("外观"), selection: option(\.look)) {
                    Text(tr("跟随系统")).tag(Preferences.Look.system)
                    Text(tr("浅色")).tag(Preferences.Look.light)
                    Text(tr("深色")).tag(Preferences.Look.dark)
                }
                .accessibilityIdentifier("look")
            }
            Section {
                Toggle(tr("标题栏一直显示用户名和地址"), isOn: option(\.showsAddress)).accessibilityIdentifier("showsAddress")
                Toggle(tr("鼠标停在服务器名称上时显示用户名和地址"), isOn: option(\.hoversAddress)).accessibilityIdentifier("hoversAddress")
                Toggle(tr("点别处时收起健康和端口转发面板"), isOn: option(\.autoHidesPanels)).accessibilityIdentifier("autoHidesPanels")
            }
            Section {
                LabeledContent(tr("配置")) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("~/.config/swell/config.vault").font(Typeface.code()).textSelection(.enabled)
                        Text(tr("已加密。密钥在这台 Mac 的登录钥匙串里，拷到别的电脑打不开。"))
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }

    private var themes: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("换主题不只是换颜色，布局、按钮和动画都会跟着换。连接不会断开。")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 14) { ForEach(Themes.all, id: \.id) { ThemeCard(theme: $0, library: library) } }
            VStack(alignment: .leading, spacing: 3) {
                Toggle(tr("播放动画"), isOn: option(\.animates)).accessibilityIdentifier("animates")
                Text(tr("关掉后，面板、列表和按钮都直接到位，不滑动也不回弹。")).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 20)
            }
        }
        .padding(20)
    }

    private var terminal: some View {
        Form {
            Section {
                Picker(tr("深浅"), selection: option(\.terminalLook)) {
                    Text(tr("和界面一致")).tag(Preferences.TerminalLook.app)
                    Text(tr("始终浅色")).tag(Preferences.TerminalLook.light)
                    Text(tr("始终深色")).tag(Preferences.TerminalLook.dark)
                }
                .accessibilityIdentifier("terminalLook")
                scheme(tr("浅色时的配色"), \.lightScheme, isDark: false).accessibilityIdentifier("lightScheme")
                scheme(tr("深色时的配色"), \.darkScheme, isDark: true).accessibilityIdentifier("darkScheme")
            }
            Section {
                Stepper(
                    tr("终端字号：{0}", Int(library.fontSize)),
                    value: Binding(get: { library.fontSize }, set: { library.setFontSize($0) }), in: 9...28)
                Toggle(tr("光标闪烁"), isOn: option(\.blinksCursor)).accessibilityIdentifier("blinksCursor")
                Toggle(tr("选中文字后，按右键直接复制"), isOn: option(\.rightClickCopies)).accessibilityIdentifier("rightClickCopies")
            }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }

    private func scheme(_ title: String, _ path: WritableKeyPath<Preferences, String>, isDark: Bool) -> some View {
        VStack(spacing: 8) {
            Picker(title, selection: option(path)) {
                ForEach(TerminalScheme.all(isDark: isDark)) { Text($0.name).tag($0.id) }
            }
            TerminalSample(theme: TerminalScheme.theme(library.preferences[keyPath: path], isDark: isDark, water: workspace.selectedServer?.water ?? .stream))
        }
    }
}

/// 一个主题：缩略图、名字、一句话。
private struct ThemeCard: View {
    let theme: any Theme
    let library: ServerLibrary

    var body: some View {
        let isSelected = Themes.current.id == theme.id
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button { Reveal.use(theme.id, in: library) } label: {
            VStack(alignment: .leading, spacing: 6) {
                theme.preview().frame(height: 104).frame(maxWidth: .infinity).clipShape(shape)
                    .overlay { shape.strokeBorder(Color(nsColor: .separatorColor)) }
                    .padding(3)
                    .overlay { RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.accentColor, lineWidth: isSelected ? 3 : 0) }
                HStack(spacing: 5) {
                    Text(theme.title).font(.system(size: 13, weight: .semibold))
                    if isSelected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                }
                .padding(.leading, 4)
                Text(theme.summary).font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 4)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.title).accessibilityAddTraits(isSelected ? .isSelected : []).accessibilityIdentifier("theme.\(theme.id)")
    }
}

extension Preferences.Look {
    /// 设给整个 App；nil 是跟随系统。
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
