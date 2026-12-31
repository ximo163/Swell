import SwiftUI

/// 表单里的一行：左边名字，右边内容。
struct FormRow<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(Typeface.body(12)).foregroundStyle(Palette.inkSoft).frame(width: 84, alignment: .trailing)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 凹下去的输入框：和浮起的按钮正好相反，一眼分得出哪个是填的、哪个是按的。
struct InsetField: ViewModifier {
    var font: Font
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(font)
            .foregroundStyle(Palette.ink)
            .focused($isFocused)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.bank.opacity(0.7))
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isFocused ? Palette.accent : Palette.hairline, lineWidth: isFocused ? 1.5 : 1)
            }
            .animation(Motion.settle, value: isFocused)
    }
}

extension View {
    func insetField(_ font: Font = Typeface.body(13)) -> some View { modifier(InsetField(font: font)) }
}

/// 分段选择。选中的那块会滑过去，到位时晃一下。
struct SegmentedChoice<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    @Namespace private var space

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let isSelected = option.value == selection
                Button {
                    withAnimation(Motion.glide) { selection = option.value }
                } label: {
                    Text(option.title)
                        .font(Typeface.title(12, isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Palette.ink : Palette.inkSoft)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.stone)
                                    .shadow(color: Palette.shadow.opacity(0.14), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "thumb", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                        .nudge(isSelected, amount: 0.10)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.ink.opacity(0.07)) }
    }
}

/// 开关。圆珠滑动时被拉长，停下时弹回圆形。
struct StreamToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Track(isOn: configuration.$isOn)
    }

    private struct Track: View {
        @Binding var isOn: Bool
        @State private var stretch: CGFloat = 0
        @Environment(\.accessibilityReduceMotion) private var still

        var body: some View {
            Button {
                if !still {
                    stretch = 7
                    withAnimation(Motion.release(mass: 0.8)) { stretch = 0 }
                }
                withAnimation(Motion.glide) { isOn.toggle() }
            } label: {
                Capsule().fill(isOn ? Palette.accent : Palette.ink.opacity(0.18))
                    .frame(width: 34, height: 20)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Capsule().fill(.white).frame(width: max(16 + stretch, 13), height: 16)
                            .shadow(color: .black.opacity(0.22), radius: 1, y: 0.5)
                            .padding(2)
                    }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(isOn ? "1" : "0")
        }
    }
}
