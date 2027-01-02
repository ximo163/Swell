import SwellCore
import SwiftUI

/// 已连接：标题栏、终端，以及从按钮里冒出来的面板。
struct StreamSession: View {
    let server: Server
    let session: Session
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @Environment(\.colorScheme) private var scheme
    @State private var room: CGFloat = 0

    var body: some View {
        SessionScaffold(server: server, session: session) { isDropping in
            VStack(spacing: 0) {
                // 悬停的地址要盖在终端上面。
                StreamBar(server: server, session: session).zIndex(1)
                terminal
                    .overlay { panel }
                    .sessionNotes(server, session, isDropping: isDropping)
            }
        }
    }

    private var terminal: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let isDark = workspace.library.preferences.terminalIsDark(scheme)
        return TerminalStage(server: server, session: session, insets: EdgeInsets(top: 14, leading: 16, bottom: 12, trailing: 6))
            .clipShape(shape)
            .overlay { shape.strokeBorder(isDark ? .white.opacity(0.07) : Palette.hairline) }
            .background { shape.fill(.black).shadow(color: .black.opacity(0.22), radius: 14, y: 6) }
    }

    /// 从按钮里冒出来，盖在终端上面，不挤压终端。
    /// 横向先弹到位，纵向软一点、晚半拍，所以先宽后长，晃一下才停。
    private var panel: some View {
        let panel = session.phase == .connected ? ui.panel : nil
        // 锚点对着标题栏上打开它的那个按钮。
        let (anchor, width): (CGFloat, CGFloat) =
            switch panel {
            case .files, nil: (0.90, 392)
            case .forwards: (0.68, 384)
            case .health: (0.45, 350)
            }
        let margin: CGFloat = 10
        let start = CGPoint(x: room - margin - width * (1 - anchor), y: margin)
        return LayerPanel(
            shown: panel.map { AnyHashable($0) },
            motion: PanelMotion(
                // 高度起点高一些：整块面板冲过头太多会跑出窗口。
                enter: .init(
                    pose: { _ in .scaled(0.45, 0.7, around: start) }, x: .spring(stiffness: 230, ratio: 0.46),
                    y: .spring(stiffness: 190, ratio: 0.5), opacity: .easeOut(0.1)),
                leave: .init(
                    pose: { .scaled(0.4, 0.4, around: CGPoint(x: $0.minX + $0.width * anchor, y: $0.minY)) }, x: .easeIn(0.13),
                    y: .easeIn(0.13), opacity: .easeIn(0.13))),
            insets: EdgeInsets(top: margin, leading: margin, bottom: margin, trailing: margin)
        ) {
            if let panel {
                Bubble { PanelContent(panel: panel, server: server, session: session).frame(width: width) }
                    .background { if panel.hidesOnOutsideClick(workspace.library.preferences) { OutsideClick { ui.panel = nil } } }
                    .onExitCommand { ui.panel = nil }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
    }
}

// MARK: - 标题栏

private struct StreamBar: View {
    let server: Server
    let session: Session
    @Environment(UIState.self) private var ui
    @State private var room: CGFloat = 0

    var body: some View {
        HStack(spacing: 8) {
            ServerHeading(server: server, size: 20)
            tabs.padding(.leading, 6)
            Spacer(minLength: 8)
            // 服务器的名称比读数旁边的字重要，地方不宽裕就先换成图标。
            PanelButton(panel: .health, session: session, isWide: room > 740).background { OutsideClick.Spared() }
            PanelButton(panel: .forwards, session: session).background { OutsideClick.Spared() }
            PanelButton(panel: .files, session: session)
        }
        .padding(.leading, 6).padding(.trailing, 4)
        .frame(height: 60)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
        .disabled(session.phase != .connected)
    }

    private var tabs: some View {
        HStack(spacing: 6) {
            if session.terminals.count > 1 {
                ForEach(session.terminals) { tab in
                    Button { session.activeTerminal = tab.id } label: { Text("\(tab.number)").font(Typeface.figure(12.5, .bold)) }
                        .buttonStyle(.toggle(session.activeTerminal == tab.id, size: .small))
                        .accessibilityLabel(tr("终端 {0}", tab.number)).accessibilityIdentifier("bar.terminal.\(tab.number)")
                        .contextMenu { Button(tr("关闭终端")) { session.closeTerminal(tab.id) } }
                        .transition(.scale(scale: 0.2).combined(with: .opacity))
                }
            }
            Button { session.newTerminal() } label: { Image(systemName: "plus").font(.system(size: 11, weight: .heavy)) }
                .buttonStyle(.icon).help(tr("新终端")).accessibilityLabel(tr("新终端")).accessibilityIdentifier("bar.newTerminal")
        }
        .animation(Motion.bubbleX, value: session.terminals.map(\.id))
    }
}
