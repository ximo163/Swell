import SwellCore
import SwiftUI

// 各页面用的控件。这里只说“是什么”，长什么样、怎么动由当前主题决定。

/// 按钮。
struct ThemeButton: PrimitiveButtonStyle {
    /// `primary` 是一组里最该按的那个，`quiet` 是行内的小操作。
    enum Tier { case primary, secondary, quiet }
    enum Size { case small, medium, large }

    var tier: Tier = .secondary
    var size: Size = .medium
    var isDestructive = false
    /// 开关型按钮现在开没开；nil 表示不是开关。
    var isOn: Bool?
    /// 只有一个图标。
    var isIcon = false

    func makeBody(configuration: Configuration) -> some View { Face(look: self, button: Button(configuration)) }

    /// 单独一层，换主题时才会跟着重画。
    private struct Face: View {
        let look: ThemeButton
        let button: Button<PrimitiveButtonStyleConfiguration.Label>
        var body: some View { Themes.current.button(look, button) }
    }
}

extension PrimitiveButtonStyle where Self == ThemeButton {
    static var primary: ThemeButton { ThemeButton(tier: .primary) }
    static var secondary: ThemeButton { ThemeButton() }
    static var quiet: ThemeButton { ThemeButton(tier: .quiet, size: .small) }
    static var small: ThemeButton { ThemeButton(size: .small) }
    static var icon: ThemeButton { ThemeButton(size: .small, isIcon: true) }
    static var destructive: ThemeButton { ThemeButton(tier: .primary, isDestructive: true) }
    static func toggle(_ isOn: Bool, size: ThemeButton.Size = .medium) -> ThemeButton { ThemeButton(size: size, isOn: isOn) }
}

/// 开关。
struct ThemeToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: ToggleStyleConfiguration
        var body: some View { Themes.current.toggle(configuration) }
    }
}

/// 分段选择。
struct SegmentedChoice<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        Themes.current.segments(
            options.map(\.title),
            Binding(
                get: { options.firstIndex { $0.value == selection } ?? 0 },
                set: { if options.indices.contains($0) { selection = options[$0].value } }))
    }
}

/// 输入框。
struct InsetField: ViewModifier {
    var font: Font
    /// 一出现就把光标放进来。
    var startsFocused: Bool
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        Themes.current.field(AnyView(content.focused($isFocused)), font, isFocused: isFocused)
            .task {
                guard startsFocused else { return }
                // 刚出现的那一刻输入框还不在窗口里，要等一拍。
                try? await Task.sleep(for: .milliseconds(60))
                isFocused = true
            }
    }
}

extension View {
    /// 要自动聚焦就用 `startsFocused`，不要在外面再套一层 `focused`：两层会互相抵消。
    func insetField(_ font: Font = Typeface.body(13), startsFocused: Bool = false) -> some View {
        modifier(InsetField(font: font, startsFocused: startsFocused))
    }
}

/// 居中的卡片，盖住整个窗口。
struct CardOverlay<Content: View>: View {
    var width: CGFloat = 440
    var onDismiss: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        Themes.current.card(width: width, onDismiss: onDismiss, AnyView(content))
            .onExitCommand(perform: onDismiss)
            .transition(Themes.current.cardTransition)
            .accessibilityAddTraits(.isModal)
    }
}
