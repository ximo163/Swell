import SwellCore
import SwiftUI

/// 窗口的底：浅浅一层水色，两个对角晕得深一点。换服务器时整个窗口跟着换颜色。
struct Atmosphere: View {
    let water: Tint

    var body: some View {
        GeometryReader { proxy in
            let reach = max(proxy.size.width, proxy.size.height) * 0.62
            ZStack {
                water.colors.wash
                RadialGradient(colors: [water.colors.glow.opacity(0.62), water.colors.glow.opacity(0)], center: .topLeading, startRadius: 0, endRadius: reach)
                RadialGradient(colors: [water.colors.glow.opacity(0.62), water.colors.glow.opacity(0)], center: .bottomTrailing, startRadius: 0, endRadius: reach)
            }
        }
        .animation(.smooth(duration: 0.55), value: water)
    }
}

/// 从按钮里冒出来的面板，盖在终端上面，不挤压终端。
/// 横向先弹到位，纵向软一点、晚半拍，所以先宽后长，晃一下才停。
struct Bubble<Content: View>: View {
    /// 从哪里冒出来，对准打开它的那个按钮。
    var anchor: UnitPoint
    @ViewBuilder var content: Content
    @State private var width: CGFloat = 0.45
    /// 高度起点高一些：整块面板冲过头太多会跑出窗口。
    @State private var height: CGFloat = 0.7
    @State private var opacity = 0.0
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        content
            .clipShape(shape)
            .background {
                shape.fill(Palette.card)
                    .overlay { shape.strokeBorder(Palette.hairline) }
                    .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
                    .shadow(color: .black.opacity(0.34), radius: 28, y: 14)
            }
            // 面板和里面的内容作为一个整体动，不加的话各算各的位移。
            .geometryGroup()
            .scaleEffect(x: still ? 1 : width, y: still ? 1 : height, anchor: anchor)
            .opacity(opacity)
            .onAppear {
                withAnimation(.easeOut(duration: 0.1)) { opacity = 1 }
                withAnimation(Motion.bubbleX) { width = 1 }
                withAnimation(Motion.bubbleY) { height = 1 }
            }
            .transition(.asymmetric(
                insertion: .identity, removal: .scale(scale: still ? 1 : 0.4, anchor: anchor).combined(with: .opacity).animation(.easeIn(duration: 0.13))))
    }
}

/// 居中的卡片。从下面弹上来，落定前晃一下。
struct CardOverlay<Content: View>: View {
    var width: CGFloat = 440
    var onDismiss: () -> Void
    @ViewBuilder var content: Content
    @State private var scaleX: CGFloat = 0.72
    @State private var scaleY: CGFloat = 0.5
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.water) private var water

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        ZStack {
            water.colors.wash.opacity(0.78).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}
            content
                .frame(width: width)
                .background {
                    shape.fill(Palette.card)
                        .overlay { shape.strokeBorder(Palette.hairline) }
                        .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                        .shadow(color: .black.opacity(0.20), radius: 32, y: 18)
                }
                .geometryGroup()
                .scaleEffect(x: still ? 1 : scaleX, y: still ? 1 : scaleY, anchor: .bottom)
                .padding(24)
        }
        .onExitCommand(perform: onDismiss)
        .onAppear {
            withAnimation(Motion.bubbleX) { scaleX = 1 }
            withAnimation(Motion.bubbleY) { scaleY = 1 }
        }
        .transition(.opacity.animation(.easeOut(duration: 0.12)))
        .accessibilityAddTraits(.isModal)
    }
}
