import SwellCore
import SwiftUI

/// 溪流：每台服务器是一只装水的玻璃罐，能按的东西都是软糖，整个窗口染成服务器的颜色。
struct StreamTheme: Theme {
    let id = "stream"
    var title: String { tr("溪流") }
    var summary: String { tr("服务器是装着水的玻璃罐，按钮像软糖，按下去会弹。") }

    static let strainedLip = Palette.dynamic(0x86281A, 0xA34A38)

    private static let palette: Inks = {
        let ink = Palette.dynamic(0x16202B, 0xEAF0F4)
        return Inks(
            ink: ink, inkSoft: Palette.dynamic(0x4D5A68, 0xAAB7C2), inkNS: Palette.dynamicNS(0x16202B, 0xEAF0F4),
            inkFaintNS: Palette.dynamicNS(0x667280, 0x8C99A5), hairline: ink.opacity(0.09), canvas: Palette.dynamic(0xFFFFFF, 0x1D2730),
            card: Palette.dynamic(0xFFFFFF, 0x1D2730), face: Palette.dynamic(0xFFFFFF, 0x2E3B47), well: ink.opacity(0.065),
            calm: Palette.dynamic(0x1E8560, 0x5CC79F), busy: Palette.dynamic(0xA8690A, 0xE5AE55),
            strained: Palette.dynamic(0xC2412D, 0xF07F68), onStatus: Palette.dynamic(0xFFFFFF, 0x1E0F0A))
    }()
    var inks: Inks { Self.palette }

    private static let motion = Moves(
        press: Motion.spring(1400, ratio: 0.6), rise: Motion.spring(520, ratio: 0.24),
        // 形状比高度更软，晃得更久。
        relax: Motion.spring(380, ratio: 0.18),
        // 横向先到，纵向软一点，晚半拍。
        bubbleX: Motion.spring(230, ratio: 0.46), bubbleY: Motion.spring(190, ratio: 0.5),
        // 前沿快，后沿慢，中间就被拉长了。
        leading: Motion.spring(480, ratio: 0.48), lagging: Motion.spring(200, ratio: 0.46),
        fill: Motion.spring(70, ratio: 0.38), layout: Motion.spring(260, ratio: 0.72), settle: .smooth(duration: 0.22), nudge: .wobble)
    var moves: Moves { Self.motion }

    let corners = Corners(row: 14, tile: 9, banner: 22, stage: 18)
    let signs = Signs(latency: "drop", calm: "drop", busy: "drop.halffull", strained: "drop.fill")
    let files = FileLook(rowHeight: 40, usesSystemIcons: false, tileRadius: 9, isOneLine: false, selectionRadius: 13, selectionInset: 10)
    var tintLabel: String { tr("水色") }

    /// 圆体、粗一档，和软糖一样的按钮才配得上。
    func titleFont(_ size: CGFloat, _ weight: Font.Weight) -> Font { .system(size: size, weight: weight, design: .rounded) }
    func figureFont(_ size: CGFloat, _ weight: Font.Weight) -> Font { .system(size: size, weight: weight, design: .rounded).monospacedDigit() }

    private static let accents = Dictionary(uniqueKeysWithValues: Tint.allCases.map { tint in
        let water = WaterColors.of(tint)
        return (
            tint,
            Accent(
                base: water.base, top: water.top, lip: water.lip, ink: water.ink, wash: water.wash, glow: water.glow, rim: water.rim,
                on: water.on, lit: water.on, baseNS: water.baseNS, inkNS: water.inkNS)
        )
    })
    func accent(_ tint: Tint) -> Accent { Self.accents[tint]! }
    func terminal(_ tint: Tint, isDark: Bool) -> TerminalTheme { .stream(tint, isDark: isDark) }

    // MARK: 控件

    func shell() -> AnyView { AnyView(StreamShell()) }
    func minWidth(_ library: ServerLibrary) -> CGFloat { library.isSidebarWide ? 880 : 760 }

    func button(_ look: ThemeButton, _ button: Button<PrimitiveButtonStyleConfiguration.Label>) -> AnyView {
        AnyView(button.buttonStyle(JellyButton(tier: look.tier, size: look.size, isDestructive: look.isDestructive, isOn: look.isOn ?? false)))
    }

    func toggle(_ configuration: ToggleStyleConfiguration) -> AnyView { AnyView(Toggle(configuration).toggleStyle(JellyToggle())) }
    func segments(_ titles: [String], _ index: Binding<Int>) -> AnyView { AnyView(JellySegments(titles: titles, index: index)) }
    func field(_ content: AnyView, _ font: Font, isFocused: Bool) -> AnyView {
        AnyView(StreamField(content: content, font: font, isFocused: isFocused))
    }
    func card(width: CGFloat, onDismiss: @escaping () -> Void, _ content: AnyView) -> AnyView {
        AnyView(StreamCard(width: width, content: content))
    }
    var cardTransition: AnyTransition { .opacity.animation(.easeOut(duration: 0.12)) }

    func swatch(_ tint: Tint, isSelected: Bool, action: @escaping () -> Void) -> AnyView {
        AnyView(
            Button(action: action) {
                Vessel(size: 36, paint: .init(tint), level: isSelected ? 0.74 : 0.42, isSelected: isSelected, beat: isSelected ? 1 : 0)
            }
            .buttonStyle(VesselButton()))
    }

    func badge(_ server: Server, _ session: Session, size: CGFloat, beat: Int) -> AnyView {
        AnyView(Vessel(size: size, paint: .init(server.water), level: session.fill, letter: server.initial, beat: beat, strength: 1.3))
    }

    func gauges(_ readings: [Reading], _ tint: Tint) -> AnyView { AnyView(StreamGauges(readings: readings, water: tint)) }
    func preview() -> AnyView { AnyView(StreamPreview()) }
}

// MARK: - 窗口

private struct StreamShell: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.water) private var water

    var body: some View {
        HStack(spacing: 0) {
            StreamRail().frame(width: StreamRail.width(isWide: workspace.library.isSidebarWide))
            StageSwitch { server, session in
                Group {
                    if session.showsTerminal {
                        StreamSession(server: server, session: session)
                    } else {
                        StreamServerPage(server: server, session: session)
                    }
                }
                .id(server.id)
            } empty: {
                EmptyPage(style: VesselButton())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).padding([.trailing, .bottom], 12)
        }
        .background { Atmosphere(water: water) }
    }
}

// MARK: - 健康面板

/// 一只罐子一项，水位就是占用。
private struct StreamGauges: View {
    let readings: [Reading]
    let water: Tint
    @State private var isPoured = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(readings) { reading in
                if reading.metric != readings.first?.metric { Spacer() }
                gauge(reading)
            }
        }
        // 面板先冒出来，水再倒进去。
        .task {
            try? await Task.sleep(for: .milliseconds(160))
            isPoured = true
        }
    }

    private func gauge(_ reading: Reading) -> some View {
        VStack(spacing: 2) {
            Vessel(
                size: 84, paint: .init(water, level: reading.level), level: isPoured ? reading.value ?? 0 : 0, beat: isPoured ? 1 : 0, strength: 0.7)
            Text(Format.percent(reading.value)).font(Typeface.figure(19, .heavy)).contentTransition(.numericText()).padding(.top, 7)
            Text(reading.metric.title).font(Typeface.body(12, .semibold)).foregroundStyle(Palette.inkSoft)
            Text(reading.note).font(Typeface.figure(10, .regular)).foregroundStyle(Palette.inkFaint).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(width: 100)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 缩略图

private struct StreamPreview: View {
    var body: some View {
        let water = WaterColors.of(.stream)
        HStack(spacing: 7) {
            VStack(spacing: 6) {
                ForEach([Tint.stream, .sky, .wisteria], id: \.self) { jar($0, $0 == .stream ? 0.7 : 0.3) }
                Spacer(minLength: 0)
            }
            .padding(.top, 14)
            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    Capsule().fill(water.ink).frame(width: 30, height: 6)
                    Spacer(minLength: 0)
                    candy(water.base, water.lip)
                    candy(Palette.dynamic(0xFFFFFF, 0x2E3B47), water.rim)
                }
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: Palette.hex(water.deep)))
                    .overlay(alignment: .topLeading) { PreviewLines(color: .white.opacity(0.55)).padding(7) }
            }
        }
        .padding(8)
        .background { LinearGradient(colors: [water.glow, water.wash], startPoint: .topLeading, endPoint: .bottomTrailing) }
    }

    private func jar(_ tint: Tint, _ level: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return shape.fill(Palette.dynamic(0xFFFFFF, 0x1D2730)).frame(width: 17, height: 17)
            .overlay(alignment: .bottom) { WaterColors.of(tint).base.frame(height: 17 * level) }
            .clipShape(shape)
    }

    private func candy(_ top: Color, _ side: Color) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(side).frame(width: 18, height: 11)
            .overlay(alignment: .top) { RoundedRectangle(cornerRadius: 4, style: .continuous).fill(top).frame(height: 9) }
    }
}

/// 缩略图里代表终端文字的几道杠。
struct PreviewLines: View {
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach([34, 52, 26, 44] as [CGFloat], id: \.self) { Capsule().fill(color).frame(width: $0, height: 3) }
        }
    }
}
