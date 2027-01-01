import SwellCore
import SwiftUI

/// 表单里的一行：左边名字，右边内容。
struct FormRow<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 14) {
            Text(label).font(Typeface.body(12.5, .medium)).foregroundStyle(Palette.inkSoft).frame(width: 78, alignment: .trailing)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 凹下去的输入框：和鼓起来的按钮正好相反，一眼分得出哪个是填的、哪个是按的。
struct InsetField: ViewModifier {
    var font: Font
    @FocusState private var isFocused: Bool
    @Environment(\.water) private var water

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .textFieldStyle(.plain)
            .font(font)
            .foregroundStyle(Palette.ink)
            .focused($isFocused)
            .padding(.horizontal, 12)
            .frame(height: 35)
            .background {
                shape.fill(Palette.well)
                shape.strokeBorder(water.colors.base, lineWidth: 2.5).opacity(isFocused ? 1 : 0)
                    .scaleEffect(isFocused ? 1 : 1.04)
            }
            .animation(Motion.leading, value: isFocused)
    }
}

extension View {
    func insetField(_ font: Font = Typeface.body(13)) -> some View { modifier(InsetField(font: font)) }
}

/// 一段从 `start` 到 `end` 的胶囊，两头各动各的。位置是 0...1 的比例，换尺寸时不用重算。
private struct Slug: Shape {
    var start: CGFloat
    var end: CGFloat
    var radius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(start, end) }
        set {
            start = newValue.first
            end = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let left = rect.minX + rect.width * start
        let width = max(rect.width * (end - start), rect.height * 0.6)
        // 拉得越长就越细，像一滴水被扯开。
        let thin = min(max((end - start) / max(restWidth, 0.01) - 1, 0), 1) * rect.height * 0.14
        return Path(roundedRect: CGRect(x: left, y: rect.minY + thin, width: width, height: rect.height - thin * 2), cornerRadius: radius)
    }

    /// 静止时的长度，用来判断现在拉长了多少。
    var restWidth: CGFloat
}

/// 分段选择。滑块前沿先冲过去，后沿再跟上，中间被拉长，到位后弹一下。
struct SegmentedChoice<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    @State private var start: CGFloat = 0
    @State private var end: CGFloat = 0
    @Environment(\.water) private var water
    @Environment(\.accessibilityReduceMotion) private var still

    private var step: CGFloat { 1 / CGFloat(options.count) }
    private var index: Int { options.firstIndex { $0.value == selection } ?? 0 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let isSelected = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title)
                        .font(Typeface.title(12.5))
                        .foregroundStyle(isSelected ? water.colors.on : Palette.inkSoft)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .contentShape(Rectangle())
                        .nudge(isSelected, amount: isSelected ? -0.14 : 0)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .background { Slug(start: start, end: end, radius: 10, restWidth: step).fill(water.colors.base) }
        .padding(3)
        .background { RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Palette.well) }
        .animation(Motion.settle, value: selection)
        .onAppear {
            start = CGFloat(index) * step
            end = start + step
        }
        .onChange(of: index) {
            let target = CGFloat(index) * step
            let isForward = target > start
            withAnimation(still ? nil : isForward ? Motion.lagging : Motion.leading) { start = target }
            withAnimation(still ? nil : isForward ? Motion.leading : Motion.lagging) { end = target + step }
        }
    }
}

/// 开关。圆珠滑动时被拉成一条，停下时弹回圆形。
struct JellyToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Track(isOn: configuration.$isOn) }

    private struct Track: View {
        @Binding var isOn: Bool
        @State private var start: CGFloat = 0
        @State private var end: CGFloat = 0
        @Environment(\.water) private var water
        @Environment(\.accessibilityReduceMotion) private var still

        private static let knob: CGFloat = 0.52

        var body: some View {
            Button { isOn.toggle() } label: {
                Capsule().fill(isOn ? water.colors.base : Palette.ink.opacity(0.18))
                    .frame(width: 44, height: 26)
                    .overlay {
                        Slug(start: start, end: end, radius: 10, restWidth: Self.knob).fill(.white)
                            .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                            .padding(3)
                    }
                    .contentShape(Capsule())
                    .animation(Motion.settle, value: isOn)
            }
            .buttonStyle(.plain)
            .onAppear {
                start = isOn ? 1 - Self.knob : 0
                end = start + Self.knob
            }
            .onChange(of: isOn) {
                let target = isOn ? 1 - Self.knob : 0
                withAnimation(still ? nil : isOn ? Motion.lagging : Motion.leading) { start = target }
                withAnimation(still ? nil : isOn ? Motion.leading : Motion.lagging) { end = target + Self.knob }
            }
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(isOn ? "1" : "0")
        }
    }
}

/// 卡片和面板里的提示小片。
struct Chip: View {
    let symbol: String
    let text: String

    var body: some View {
        Label(text, systemImage: symbol).font(Typeface.body(12, .medium)).foregroundStyle(Palette.inkSoft).lineLimit(1)
            .padding(.horizontal, 12).frame(height: 30)
            .background { Capsule().fill(Palette.card.opacity(0.75)) }
    }
}
