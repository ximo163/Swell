import SwellCore
import SwiftUI

/// 边栏在左，右边是一整块内容，中间只隔一条细线。
struct MacShell: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let hidesSidebar = workspace.library.preferences.hidesSidebar
        HStack(spacing: 0) {
            if !hidesSidebar {
                MacSidebar().frame(width: 212)
                Divider()
            }
            StageSwitch { server, session in
                Group {
                    if session.showsTerminal {
                        MacSession(server: server, session: session)
                    } else {
                        MacServerPage(server: server, session: session)
                    }
                }
                .id(server.id)
            } empty: {
                EmptyPage(style: MacStill(), iconSize: 112).overlay(alignment: .topLeading) { MacToolbar { EmptyView() } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - 边栏

private struct MacSidebar: View {
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @State private var query = ""

    private var library: ServerLibrary { workspace.library }

    var body: some View {
        VStack(spacing: 0) {
            // 让出红绿灯的位置，这一条也是拖动窗口的地方。
            Color.clear.frame(height: 38)
            search.padding(.horizontal, 10).padding(.bottom, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if query.isEmpty {
                        ForEach(library.outline) { row in line(row) }
                    } else {
                        let found = library.search(query)
                        ForEach(found) { MacServerRow(server: $0, session: workspace.session($0.id), depth: 0, place: library.path(of: $0.folderID)) }
                        if found.isEmpty { Text(tr("没有找到")).foregroundStyle(Palette.inkSoft).frame(maxWidth: .infinity).padding(.top, 20) }
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 8)
            }
            .sidebarMenu()
            .dropDestination(for: String.self) { items, _ in library.drop(items, into: nil) }
            Divider()
            HStack(spacing: 2) {
                Button { ui.newServer(in: workspace) } label: { Image(systemName: "plus") }
                    .help(tr("新建服务器")).accessibilityLabel(tr("新建服务器")).accessibilityIdentifier("sidebar.new")
                Button { ui.naming = .init() } label: { Image(systemName: "folder.badge.plus") }
                    .help(tr("新建文件夹")).accessibilityLabel(tr("新建文件夹")).accessibilityIdentifier("sidebar.newFolder")
                Spacer()
            }
            .buttonStyle(MacToolButton(isOn: false, isSmall: true))
            .disabled(library.state != .ready)
            .padding(.horizontal, 8).frame(height: 32)
        }
        .background { MacMaterial(material: .sidebar) }
    }

    private var search: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Palette.inkSoft)
            TextField(tr("搜索名称或地址"), text: $query).textFieldStyle(.plain).font(.system(size: 12.5)).accessibilityIdentifier("sidebar.search")
                .onExitCommand { query = "" }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.inkSoft) }
                    .buttonStyle(.plain).accessibilityLabel(tr("取消"))
            }
        }
        .padding(.horizontal, 7).frame(height: 26)
        .background { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.ink.opacity(0.07)) }
    }

    @ViewBuilder private func line(_ row: OutlineRow) -> some View {
        switch row {
        case .folder(let folder, let depth):
            MacFolderRow(folder: folder, depth: depth)
                .dropDestination(for: String.self) { items, _ in library.drop(items, into: folder.id) }
        case .server(let server, let depth):
            MacServerRow(server: server, session: workspace.session(server.id), depth: depth, place: "")
        }
    }
}

private struct MacFolderRow: View {
    let folder: SwellCore.Folder
    let depth: Int
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let library = workspace.library
        let amount = tr("{0} 台", library.allServers(in: folder.id).count)
        Button { library.toggle(folder) } label: {
            HStack(spacing: 5) {
                Image(systemName: folder.isCollapsed == true ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.inkSoft).frame(width: 10)
                Image(systemName: "folder").foregroundStyle(Color(nsColor: .controlAccentColor))
                Text(folder.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if folder.isCollapsed == true, library.hasLive(in: folder, workspace) { LiveDot() }
            }
            .font(.system(size: 13))
            .padding(.leading, 4 + CGFloat(depth) * 14).padding(.trailing, 8).frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(library.path(of: folder.id))
        .accessibilityLabel("\(folder.name), \(amount)").accessibilityIdentifier("folder.\(folder.name)")
        .contextMenu { FolderMenu(folder: folder) }
        .draggable(folder.id.uuidString)
    }
}

private struct MacServerRow: View {
    let server: Server
    let session: Session
    let depth: Int
    /// 搜索时写明在哪个文件夹里。
    let place: String
    @Environment(Workspace.self) private var workspace
    @State private var isHovering = false

    var body: some View {
        let isSelected = workspace.selection == server.id
        Button { workspace.selection = server.id } label: {
            HStack(spacing: 7) {
                MacBadge(tint: server.water, size: 18)
                VStack(alignment: .leading, spacing: 0) {
                    Text(server.title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                    if !place.isEmpty { Text(place).font(.system(size: 10.5)).foregroundStyle(Palette.inkSoft).lineLimit(1).truncationMode(.middle) }
                }
                Spacer(minLength: 4)
                if !isHovering || !session.isLive {
                    TerminalCount(session: session)
                    status
                }
            }
            .padding(.leading, 6 + CGFloat(depth) * 14).padding(.trailing, 8)
            .frame(height: place.isEmpty ? 28 : 36)
            .background { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.ink.opacity(isSelected ? 0.12 : 0)) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count: 2).onEnded { session.connect() })
        .help(server.tip(workspace.library.preferences))
        .accessibilityLabel("\(server.title), \(session.phase.title)").accessibilityIdentifier("server.\(server.title)")
        .overlay(alignment: .trailing) {
            if session.isLive, isHovering { MacUnplug(session: session).padding(.trailing, 3) }
        }
        .onHover { isHovering = $0 }
        .contextMenu { ServerMenu(server: server, session: session) }
        .draggable(server.id.uuidString)
    }

    @ViewBuilder private var status: some View {
        if session.phase == .connecting {
            ProgressView().controlSize(.mini)
        } else if let mark = session.mark {
            Image(systemName: "\(mark.symbol).circle.fill").font(.system(size: 12)).foregroundStyle(mark.color).accessibilityHidden(true)
        } else if session.phase == .connected {
            LiveDot()
        }
    }
}

/// 断开连接：插头插在插座里，鼠标移上去松开一点，点下去就拔出来。
private struct MacUnplug: View {
    let session: Session
    @State private var isOver = false
    @State private var isPulled = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Button {
            guard !isPulled else { return }
            isPulled = true
            Task {
                // 让人看到拔出来了，再断开。
                if !still { try? await Task.sleep(for: .milliseconds(180)) }
                session.disconnect()
                isPulled = false
            }
        } label: {
            HStack(spacing: isPulled ? 6 : isOver ? 3 : 0.8) {
                HStack(spacing: 0) {
                    Capsule().frame(width: 3.5, height: 1.5)
                    half(leading: 3.5, trailing: 0.8)
                        // 两根插脚，插着的时候藏在插座后面。
                        .overlay(alignment: .trailing) {
                            VStack(spacing: 2.2) { ForEach(0..<2, id: \.self) { _ in Capsule().frame(width: 3, height: 1.4) } }.offset(x: 2.6)
                        }
                }
                HStack(spacing: 0) {
                    half(leading: 0.8, trailing: 3.5)
                    Capsule().frame(width: 3.5, height: 1.5)
                }
            }
            .rotationEffect(.degrees(-45))
            .foregroundStyle(isOver ? Palette.ink : Palette.inkSoft)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isOver = $0 }
        .animation(.smooth(duration: 0.16), value: isOver)
        .animation(.smooth(duration: 0.16), value: isPulled)
        .help(tr("断开连接")).accessibilityLabel(tr("断开连接")).accessibilityIdentifier("disconnect")
    }

    private func half(leading: CGFloat, trailing: CGFloat) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: leading, bottomLeadingRadius: leading, bottomTrailingRadius: trailing, topTrailingRadius: trailing)
            .frame(width: 4.5, height: 8.5)
    }
}

// MARK: - 工具栏

/// 内容上面的一条。左边永远是收放边栏的按钮。
private struct MacToolbar<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let library = workspace.library
        HStack(spacing: 6) {
            Button { library.setPreferences { $0.hidesSidebar.toggle() } } label: { Image(systemName: "sidebar.left") }
                .buttonStyle(MacToolButton(isOn: false))
                .help(library.preferences.hidesSidebar ? tr("展开侧栏") : tr("收窄侧栏"))
                .accessibilityLabel(library.preferences.hidesSidebar ? tr("展开侧栏") : tr("收窄侧栏")).accessibilityIdentifier("sidebar.width")
            content
        }
        // 边栏收起来之后，要给红绿灯让出位置。
        .padding(.leading, library.preferences.hidesSidebar ? 78 : 8).padding(.trailing, 10)
        .frame(height: 44)
    }
}

// MARK: - 连接前

/// 和系统设置的详情页一样：上面是谁，下面一组是怎么连。
private struct MacServerPage: View {
    let server: Server
    let session: Session
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui

    var body: some View {
        VStack(spacing: 0) {
            MacToolbar { Spacer() }
            ScrollView {
                VStack(spacing: 18) {
                    HStack(spacing: 14) {
                        MacBadge(tint: server.water, size: 56)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(server.title).font(.system(size: 20, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                            Text(server.subtitle).font(Typeface.code(12)).foregroundStyle(Palette.inkSoft).lineLimit(1).truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                        Spacer(minLength: 12)
                        actions
                    }
                    if let problem = session.problem { ProblemNote(text: problem) }
                    VStack(spacing: 0) {
                        let facts = server.facts(workspace.library)
                        ForEach(facts.indices, id: \.self) { index in
                            if index > 0 { Divider().padding(.leading, 40) }
                            HStack(spacing: 10) {
                                Image(systemName: facts[index].symbol).foregroundStyle(Palette.inkSoft).frame(width: 20)
                                Text(facts[index].text).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 10)
                        }
                    }
                    .background {
                        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                        shape.fill(Palette.card).overlay { shape.strokeBorder(Palette.hairline) }
                    }
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, 28).padding(.top, 20).padding(.bottom, 28)
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if session.phase == .connecting {
            ProgressView().controlSize(.small)
            Button(tr("停止")) { session.disconnect() }.buttonStyle(ThemeButton(size: .large)).keyboardShortcut(.cancelAction)
        } else {
            Button(tr("编辑")) { ui.editing = server }.buttonStyle(ThemeButton(size: .large))
            Button(session.problem == nil ? tr("连接") : tr("重新连接")) { session.connect() }
                .buttonStyle(ThemeButton(tier: .primary, size: .large)).keyboardShortcut(.defaultAction).accessibilityIdentifier("connect")
        }
    }
}

// MARK: - 连接后

/// 终端贴着边铺满。健康和端口转发是从按钮上弹出来的小窗，文件是右边的检查器。
private struct MacSession: View {
    let server: Server
    let session: Session
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @State private var room: CGFloat = 0
    /// 每个入口按钮的中线在哪里，小窗的箭头对着它。
    @State private var anchors: [UIState.Panel: CGFloat] = [:]

    private static let inspector: CGFloat = 330
    private var panel: UIState.Panel? { session.phase == .connected ? ui.panel : nil }
    /// 窗口够宽就让终端让开，不够宽才盖在上面。
    private var pushes: Bool { panel == .files && room > 760 }

    var body: some View {
        SessionScaffold(server: server, session: session) { isDropping in
            VStack(spacing: 0) {
                toolbar.zIndex(2)
                Divider()
                if session.terminals.count > 1 {
                    MacTabs(session: session)
                    Divider()
                }
                TerminalStage(server: server, session: session)
                    .sessionNotes(server, session, isDropping: isDropping)
                    .padding(.trailing, pushes ? Self.inspector : 0)
                    .overlay(alignment: .trailing) { if panel == .files { inspector } }
                    .overlay { popover }
            }
        }
        .coordinateSpace(.named("mac.session"))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
    }

    private var toolbar: some View {
        MacToolbar {
            ServerHeading(server: server, size: 17).layoutPriority(-1)
            Spacer(minLength: 8)
            Button { session.newTerminal() } label: { Image(systemName: "plus") }
                .buttonStyle(MacToolButton(isOn: false))
                .help(tr("新终端")).accessibilityLabel(tr("新终端")).accessibilityIdentifier("bar.newTerminal")
            ForEach([UIState.Panel.health, .forwards, .files], id: \.self) { panel in
                PanelButton(panel: panel, session: session, isWide: room > 700)
                    .background { if panel != .files { OutsideClick.Spared() } }
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("mac.session")).midX } action: { anchors[panel] = $0 }
            }
        }
        .disabled(session.phase != .connected)
    }

    private var inspector: some View {
        PanelContent(panel: .files, server: server, session: session)
            .frame(width: Self.inspector).frame(maxHeight: .infinity)
            .background { Palette.canvas.shadow(color: .black.opacity(pushes ? 0 : 0.25), radius: 12) }
            // 不能用 Divider：不在横排里时它是横着的，会从列表中间穿过去。
            .overlay(alignment: .leading) { Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1) }
            .onExitCommand { ui.panel = nil }
    }

    private var popover: some View {
        let panel = self.panel == .files ? nil : self.panel
        let width: CGFloat = panel == .forwards ? 380 : 320
        let middle = panel.flatMap { anchors[$0] } ?? room / 2
        let left = min(max(middle - width / 2, 8), max(room - width - 8, 8))
        let fade = PanelCurve.easeOut(0.12), pop = PanelCurve.smooth(0.16)
        return LayerPanel(
            shown: panel.map { AnyHashable($0) },
            motion: PanelMotion(
                enter: .init(pose: { _ in .scaled(0.94, 0.94, around: CGPoint(x: left + width / 2, y: -4)) }, x: pop, y: pop, opacity: pop),
                leave: .init(pose: { _ in PanelPose(opacity: 0) }, x: fade, y: fade, opacity: fade)),
            alignment: .topLeading, insets: EdgeInsets(top: -4, leading: left, bottom: 12, trailing: 0)
        ) {
            if let panel {
                PanelContent(panel: panel, server: server, session: session)
                    .frame(width: width)
                    .modifier(MacPopover(arrow: middle - left))
                    .background { if panel.hidesOnOutsideClick(workspace.library.preferences) { OutsideClick { ui.panel = nil } } }
                    .onExitCommand { ui.panel = nil }
            }
        }
    }
}

/// 带箭头的小窗，照系统的 popover 画。
private struct MacPopover: ViewModifier {
    let arrow: CGFloat

    func body(content: Content) -> some View {
        let shape = Outline(arrow: arrow)
        content.padding(.top, Outline.height)
            .clipShape(shape)
            .background {
                shape.fill(Palette.card).overlay { shape.stroke(Palette.hairline) }
                    .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
            }
    }

    private struct Outline: Shape {
        static let height: CGFloat = 9
        let arrow: CGFloat

        func path(in rect: CGRect) -> Path {
            let body = CGRect(x: rect.minX, y: rect.minY + Self.height, width: rect.width, height: rect.height - Self.height)
            let tip = min(max(arrow, 24), rect.width - 24)
            let box = Path(roundedRect: body, cornerRadius: 11, style: .continuous)
            var beak = Path()
            beak.move(to: CGPoint(x: tip - 10, y: body.minY + 0.5))
            beak.addLine(to: CGPoint(x: tip, y: rect.minY))
            beak.addLine(to: CGPoint(x: tip + 10, y: body.minY + 0.5))
            beak.closeSubpath()
            return box.union(beak)
        }
    }
}

/// 和系统 App 一样等宽排开的标签页。
private struct MacTabs: View {
    let session: Session

    var body: some View {
        HStack(spacing: 0) {
            ForEach(session.terminals) { tab in
                if tab.id != session.terminals.first?.id { Divider() }
                Tab(tab: tab, session: session)
            }
        }
        .frame(height: 28)
    }

    private struct Tab: View {
        let tab: TerminalTab
        let session: Session
        @State private var isHovering = false

        var body: some View {
            let isActive = session.activeTerminal == tab.id
            Button { session.activeTerminal = tab.id } label: {
                Text(tr("终端 {0}", tab.number)).font(.system(size: 12)).foregroundStyle(isActive ? Palette.ink : Palette.inkSoft)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { Palette.ink.opacity(isActive ? 0 : isHovering ? 0.10 : 0.06) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("bar.terminal.\(tab.number)")
            .overlay(alignment: .leading) {
                if isHovering {
                    Button { session.closeTerminal(tab.id) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)) }
                        .buttonStyle(MacToolButton(isOn: false, isSmall: true)).padding(.leading, 3)
                        .help(tr("关闭终端")).accessibilityLabel(tr("关闭终端"))
                }
            }
            .onHover { isHovering = $0 }
            .contextMenu { Button(tr("关闭终端")) { session.closeTerminal(tab.id) } }
        }
    }
}
