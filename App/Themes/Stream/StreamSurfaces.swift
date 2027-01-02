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

/// 冒出来的面板的底板。怎么冒出来见 `StreamSession.panel`。
struct Bubble<Content: View>: View {
    @ViewBuilder var content: Content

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
    }
}

/// 居中的卡片。从下面弹上来，落定前晃一下。
struct StreamCard: View {
    let width: CGFloat
    let content: AnyView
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
        .onAppear {
            withAnimation(Motion.bubbleX) { scaleX = 1 }
            withAnimation(Motion.bubbleY) { scaleY = 1 }
        }
    }
}
