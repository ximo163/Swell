import SwiftUI

/// 抽屉的外形。左边缘是一层膜：抽屉停下时它还在往外鼓，来回几次才平。
struct DrawerShape: Shape {
    var bulge: CGFloat
    var radius: CGFloat = 16

    var animatableData: CGFloat {
        get { bulge }
        set { bulge = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = radius
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addCurve(
            to: CGPoint(x: rect.minX, y: rect.minY + r),
            control1: CGPoint(x: rect.minX - bulge, y: rect.minY + rect.height * 0.68),
            control2: CGPoint(x: rect.minX - bulge, y: rect.minY + rect.height * 0.32))
        path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// 从右侧滑出的浮层，盖在终端上面，不挤压终端。
struct Drawer<Content: View>: View {
    /// 换内容时边缘也会荡一下。
    let identity: String
    @ViewBuilder var content: Content
    @State private var bulge: CGFloat = 34
    @State private var lag: CGFloat = 26
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        content
            .offset(x: still ? 0 : lag)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .background {
                DrawerShape(bulge: still ? 0 : bulge)
                    .fill(Palette.stone)
                    .overlay { DrawerShape(bulge: still ? 0 : bulge).stroke(Palette.hairline) }
                    .shadow(color: Palette.shadow.opacity(0.10), radius: 2, y: 1)
                    .shadow(color: Palette.shadow.opacity(0.20), radius: 26, y: 12)
            }
            .onAppear { release() }
            .onChange(of: identity) {
                bulge = 20
                lag = 14
                release()
            }
    }

    private func release() {
        withAnimation(Motion.trailing) {
            bulge = 0
            lag = 0
        }
    }
}

/// 居中的卡片。出现时像落到水面上：先压扁一点，再弹起来。
struct CardOverlay<Content: View>: View {
    var width: CGFloat = 440
    var onDismiss: () -> Void
    @ViewBuilder var content: Content
    @State private var squash: CGFloat = 0.10
    @State private var height: CGFloat = -26
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            Palette.bank.opacity(0.62).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}
            content
                .frame(width: width)
                .background {
                    RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.stone)
                        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.hairline) }
                        .shadow(color: Palette.shadow.opacity(0.10), radius: 2, y: 1)
                        .shadow(color: Palette.shadow.opacity(0.22), radius: 34, y: 18)
                }
                .modifier(Jelly(squash: still ? 0 : squash, anchor: .bottom))
                .offset(y: still ? 0 : height)
                .padding(24)
        }
        .onExitCommand(perform: onDismiss)
        .onAppear {
            withAnimation(Motion.release(mass: 1.4)) { squash = 0 }
            withAnimation(Motion.drawer) { height = 0 }
        }
        .transition(.opacity.animation(.easeOut(duration: 0.14)))
        .accessibilityAddTraits(.isModal)
    }
}
