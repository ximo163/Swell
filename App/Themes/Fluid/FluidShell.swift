import SwellCore
import SwiftUI

/// 左边像聊天列表，右边是选中的那一台。中间没有分块，整个窗口是一张纸。
struct FluidShell: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let library = workspace.library
        HStack(spacing: 0) {
            FluidList(isWide: library.isListWide).frame(width: library.isListWide ? 276 : 78)
            Rectangle().fill(Palette.hairline).frame(width: 1)
            StageSwitch { server, _ in
                // 往列表下面切，新页面从下面来；往上切就从上面来。
                FluidPager(item: server.id, axis: .vertical, order: { id in library.outline.firstIndex { $0.id == id } ?? 0 }) { id in
                    if let server = library.server(id) { FluidPage(server: server, session: workspace.session(id)) }
                }
            } empty: {
                EmptyPage(style: FluidPress(), iconSize: 128)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
    }
}

// MARK: - 有方向的翻页

/// 换内容时，新的从它该在的那一边进来，旧的往另一边退。
struct FluidPager<Item: Hashable, Content: View>: View {
    let item: Item
    let axis: Axis
    let order: (Item) -> Int
    @ViewBuilder let content: (Item) -> Content
    @State private var shown: Item
    @State private var isForward = true
    @Environment(\.accessibilityReduceMotion) private var still

    init(item: Item, axis: Axis, order: @escaping (Item) -> Int, @ViewBuilder content: @escaping (Item) -> Content) {
        self.item = item
        self.axis = axis
        self.order = order
        self.content = content
        _shown = State(initialValue: item)
    }

    var body: some View {
        ZStack {
            content(shown).frame(maxWidth: .infinity, maxHeight: .infinity).id(shown)
                .transition(.asymmetric(insertion: shift(isForward ? 1 : -1), removal: shift(isForward ? -1 : 1)))
        }
        .onChange(of: item) { old, new in
            isForward = order(new) >= order(old)
            // 先让旧的那页知道该往哪边退，下一拍再换。
            DispatchQueue.main.async { withAnimation(Motion.layout) { shown = new } }
        }
    }

    private func shift(_ side: CGFloat) -> AnyTransition {
        guard !still else { return .opacity }
        return .offset(x: axis == .horizontal ? side * 70 : 0, y: axis == .vertical ? side * 70 : 0).combined(with: .opacity)
    }
}

// MARK: - 列表

private struct FluidList: View {
    let isWide: Bool
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @FocusState private var isSearching: Bool
    @Namespace private var space

    private var library: ServerLibrary { workspace.library }

    var body: some View {
        VStack(spacing: 0) {
            // 红绿灯在左，新建在右。
            HStack(spacing: 2) {
                Spacer(minLength: 0)
                if isWide {
                    Button { ui.naming = .init() } label: { Image(systemName: "folder.badge.plus") }
                        .buttonStyle(ThemeButton(tier: .quiet, size: .small, isIcon: true))
                        .help(tr("新建文件夹")).accessibilityLabel(tr("新建文件夹")).accessibilityIdentifier("sidebar.newFolder")
                    create
                }
            }
            .padding(.trailing, 10).frame(height: 44)
            if isWide { search.padding(.horizontal, 10).padding(.bottom, 6) }
            ScrollView {
                // 两份列表整份互换，不带过场：打字时结果要立刻出来。
                // 各包一层，里面每行自己的退场就不会跟着播，否则旧的行会拖着影子。
                Group {
                    if isWide, !query.isEmpty {
                        let found = library.search(query)
                        VStack(spacing: 2) {
                            ForEach(found) { FluidRow(server: $0, session: workspace.session($0.id), depth: 0, isWide: true, place: library.path(of: $0.folderID), space: space) }
                            if found.isEmpty { Text(tr("没有找到")).foregroundStyle(Palette.inkSoft).padding(.top, 24) }
                        }
                        .transition(.identity)
                    } else {
                        VStack(spacing: 2) {
                            ForEach(library.outline) { row in
                                line(row).transition(.asymmetric(insertion: .scale(scale: 0.9).combined(with: .opacity), removal: leaving(row)))
                            }
                        }
                        .transition(.identity)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .frame(maxWidth: .infinity)
                .animation(FluidTheme.fold, value: library.outline.map(\.id))
                .animation(Motion.layout, value: workspace.selection)
            }
            .scrollIndicators(.never)
            .sidebarMenu()
            .dropDestination(for: String.self) { items, _ in library.drop(items, into: nil) }
            bottom
        }
        .disabled(library.state != .ready)
        .onChange(of: isWide) { query = "" }
    }

    /// 真的删掉了才散成碎屑；只是收进文件夹的，马上让开。
    private func leaving(_ row: OutlineRow) -> AnyTransition {
        guard row.id == ui.leaving else { return .opacity.animation(.linear(duration: 0.18)) }
        return .modifier(active: Dissolve(progress: 1), identity: Dissolve(progress: 0)).animation(.linear(duration: 0.9))
    }

    private var create: some View {
        Button { ui.newServer(in: workspace) } label: { Image(systemName: "square.and.pencil") }
            .buttonStyle(ThemeButton(tier: .quiet, size: .small, isIcon: true))
            .help(tr("新建服务器")).accessibilityLabel(tr("新建服务器")).accessibilityIdentifier("sidebar.new")
    }

    /// 点进去时“取消”从右边推进来，把输入框挤窄。
    private var search: some View {
        HStack(spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.inkSoft)
                TextField(tr("搜索名称或地址"), text: $query).textFieldStyle(.plain).focused($isSearching).accessibilityIdentifier("sidebar.search")
                    .onExitCommand { leaveSearch() }
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background { Capsule().fill(Palette.well) }
            if isSearching || !query.isEmpty {
                Button(tr("取消")) { leaveSearch() }.buttonStyle(.quiet)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .clipped()
        .animation(Motion.layout, value: isSearching || !query.isEmpty)
    }

    private func leaveSearch() {
        query = ""
        isSearching = false
    }

    private var bottom: some View {
        let layout = isWide ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(spacing: 4))
        let isDark = scheme == .dark
        return layout {
            if !isWide { create }
            Button { library.setPreferences { $0.look = isDark ? .light : .dark } } label: {
                // 太阳和月亮互相变过去。
                Image(systemName: isDark ? "sun.max.fill" : "moon.fill").contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(ThemeButton(tier: .quiet, size: .small, isIcon: true))
            .help(isDark ? tr("换成浅色") : tr("换成深色")).accessibilityLabel(isDark ? tr("换成浅色") : tr("换成深色"))
            .accessibilityIdentifier("look.toggle")
            if isWide { Spacer(minLength: 0) }
            Button { withAnimation(Motion.layout) { library.setPreferences { $0.widensSidebar = !isWide } } } label: {
                Image(systemName: "chevron.left.2").rotationEffect(.degrees(isWide ? 0 : 180))
            }
            .buttonStyle(ThemeButton(tier: .quiet, size: .small, isIcon: true))
            .help(isWide ? tr("收窄侧栏") : tr("展开侧栏")).accessibilityLabel(isWide ? tr("收窄侧栏") : tr("展开侧栏"))
            .accessibilityIdentifier("sidebar.width")
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }

    @ViewBuilder private func line(_ row: OutlineRow) -> some View {
        switch row {
        case .folder(let folder, let depth):
            FluidFolder(folder: folder, depth: depth, isWide: isWide)
                .dropDestination(for: String.self) { items, _ in library.drop(items, into: folder.id) }
        case .server(let server, let depth):
            FluidRow(server: server, session: workspace.session(server.id), depth: depth, isWide: isWide, place: "", space: space)
        }
    }
}

private struct FluidFolder: View {
    let folder: SwellCore.Folder
    let depth: Int
    let isWide: Bool
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let library = workspace.library
        let count = library.allServers(in: folder.id).count
        let amount = tr("{0} 台", count)
        let isOpen = folder.isCollapsed != true
        Button { withAnimation(FluidTheme.fold) { library.toggle(folder) } } label: {
            HStack(spacing: 7) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(isOpen ? 90 : 0))
                Text(folder.name).font(Typeface.title(12)).lineLimit(1).truncationMode(.middle)
                if isWide {
                    Spacer(minLength: 4)
                    if !isOpen, library.hasLive(in: folder, workspace) { LiveDot() }
                    Text("\(count)").font(Typeface.figure(11))
                }
            }
            .foregroundStyle(Palette.inkSoft)
            .padding(.leading, isWide ? 8 + CGFloat(depth) * 12 : 0).padding(.trailing, isWide ? 10 : 0)
            .frame(maxWidth: .infinity, alignment: isWide ? .leading : .center).frame(height: 30)
        }
        .buttonStyle(FluidPress(scale: 0.97))
        .help(library.path(of: folder.id))
        .accessibilityLabel("\(folder.name), \(amount)").accessibilityIdentifier("folder.\(folder.name)")
        .contextMenu { FolderMenu(folder: folder) }
        .draggable(folder.id.uuidString)
    }
}

/// 一行就是一台：头像、名字、现在怎样。列表收窄时头像不动，只有字淡出去。
private struct FluidRow: View {
    let server: Server
    let session: Session
    let depth: Int
    let isWide: Bool
    /// 搜索时写明在哪个文件夹里。
    let place: String
    let space: Namespace.ID
    @Environment(Workspace.self) private var workspace
    @State private var isHovering = false

    var body: some View {
        let isSelected = workspace.selection == server.id
        Button { workspace.selection = server.id } label: {
            HStack(spacing: 11) {
                FluidAvatar(server: server).frame(width: 44, height: 44).overlay(alignment: .bottomTrailing) { presence }
                if isWide {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(server.title).font(Typeface.title(13.5)).lineLimit(1).truncationMode(.middle)
                        Text(place.isEmpty ? session.phase.title : place).font(.system(size: 11.5)).foregroundStyle(Palette.inkSoft).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if !isHovering { TerminalCount(session: session) }
                    if let mark = session.mark, !isHovering {
                        Image(systemName: mark.symbol).font(.system(size: 9, weight: .heavy)).foregroundStyle(Palette.onStatus)
                            .frame(width: 19, height: 19).background { Circle().fill(mark.color) }
                            .transition(.scale(scale: 0.2).combined(with: .opacity)).accessibilityHidden(true)
                    }
                }
            }
            .padding(.leading, 8 + (isWide ? CGFloat(depth) * 12 : 0)).padding(.trailing, 10)
            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 60)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.ink.opacity(isHovering && !isSelected ? 0.045 : 0))
                    if isSelected {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(server.water.colors.base.opacity(0.15))
                            .matchedGeometryEffect(id: "selection", in: space)
                    }
                }
            }
        }
        .buttonStyle(FluidPress(scale: 0.97))
        .simultaneousGesture(TapGesture(count: 2).onEnded { session.connect() })
        .help(server.tip(workspace.library.preferences))
        .accessibilityLabel("\(server.title), \(session.phase.title)").accessibilityIdentifier("server.\(server.title)")
        .overlay(alignment: .trailing) {
            if session.isLive, isHovering, isWide {
                Button { session.disconnect() } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(ThemeButton(size: .small, isIcon: true)).padding(.trailing, 10)
                    .help(tr("断开连接")).accessibilityLabel(tr("断开连接"))
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .onHover { inside in withAnimation(Motion.settle) { isHovering = inside } }
        .contextMenu { ServerMenu(server: server, session: session) }
        .draggable(server.id.uuidString)
    }

    /// 头像右下角：连着是绿点，出了问题是别的颜色。
    @ViewBuilder private var presence: some View {
        if session.phase == .connected || session.problem != nil {
            Circle().fill(session.phase == .connected ? Palette.calm : Palette.strained).frame(width: 11, height: 11)
                .padding(2).background { Circle().fill(Palette.canvas) }
                .transition(.scale(scale: 0.1)).accessibilityHidden(true)
        }
    }
}

// MARK: - 化成碎屑

/// 从左到右一格一格碎开，往右上方飘走。
private struct Dissolve: ViewModifier, Animatable {
    var progress: Double
    @Environment(\.accessibilityReduceMotion) private var still

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    private static let spill: CGFloat = 50

    func body(content: Content) -> some View {
        let scatters = progress > 0 && !still
        content
            .opacity(scatters ? 0 : max(1 - progress * 5, 0))
            // 原来那行要立刻让位给碎屑，不能跟着一起慢慢淡出。
            .animation(nil, value: scatters)
            .overlay {
                if scatters {
                    GeometryReader { proxy in
                        Canvas { context, _ in
                            guard let picture = context.resolveSymbol(id: 0) else { return }
                            draw(picture, proxy.size, in: context)
                        } symbols: {
                            content.frame(width: proxy.size.width, height: proxy.size.height).tag(0)
                        }
                        // 往外多画一圈，飘出去的部分才不会被裁掉。
                        .padding(-Self.spill)
                    }
                    .allowsHitTesting(false)
                    .transition(.identity)
                }
            }
    }

    private func draw(_ picture: GraphicsContext.ResolvedSymbol, _ size: CGSize, in context: GraphicsContext) {
        let side: CGFloat = 8
        let columns = Int((size.width / side).rounded(.up)), rows = Int((size.height / side).rounded(.up))
        for column in 0..<columns {
            let start = Double(column) / Double(max(columns, 1)) * 0.5
            let time = (progress - start) / 0.5
            guard time < 1 else { continue }
            let drift = CGFloat(max(time, 0) * max(time, 0))
            for row in 0..<rows {
                // 每一格的去向固定，画面才连得起来。
                let seed = UInt32(truncatingIfNeeded: column &* 7919 &+ row &* 104_729) &* 2_654_435_761
                let a = CGFloat(seed >> 8 & 0xFF) / 255, b = CGFloat(seed >> 20 & 0xFF) / 255
                var piece = context
                piece.opacity = 1 - max(time, 0)
                piece.translateBy(x: Self.spill + drift * (12 + 30 * a), y: Self.spill - drift * (40 * b - 8))
                piece.clip(to: Path(CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side)))
                piece.draw(picture, at: CGPoint(x: size.width / 2, y: size.height / 2))
            }
        }
    }
}

// MARK: - 右边的一页

/// 没连接时是它的资料页，连上后头像缩进标题栏，终端从下面升起来。两种样子是同一页。
private struct FluidPage: View {
    let server: Server
    let session: Session
    @Namespace private var space

    var body: some View {
        ZStack {
            if session.showsTerminal {
                FluidSession(server: server, session: session, space: space)
            } else {
                FluidProfile(server: server, session: session, space: space)
            }
        }
        .animation(Motion.layout, value: session.showsTerminal)
    }
}

private struct FluidProfile: View {
    let server: Server
    let session: Session
    let space: Namespace.ID
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @State private var turns = 0.0

    private var isConnecting: Bool { session.phase == .connecting }

    var body: some View {
        VStack(spacing: 0) {
            FluidAvatar(server: server).matchedGeometryEffect(id: "avatar", in: space).frame(width: 116, height: 116)
                .scaleEffect(isConnecting ? 0.88 : 1)
                .overlay {
                    Circle().trim(from: 0, to: 0.28).stroke(server.water.colors.base, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(turns * 360)).opacity(isConnecting ? 1 : 0)
                }
                .animation(Motion.layout, value: isConnecting)
            Text(server.title).font(Typeface.title(27, .heavy)).lineLimit(1).minimumScaleFactor(0.5).padding(.top, 18)
            Text(isConnecting ? tr("正在连接") : server.subtitle).font(.system(size: 13.5)).foregroundStyle(Palette.inkSoft).textSelection(.enabled)
                .contentTransition(.opacity).animation(Motion.settle, value: isConnecting).padding(.top, 4)

            HStack(spacing: 10) {
                if isConnecting {
                    Button(tr("停止")) { session.disconnect() }.buttonStyle(ThemeButton(size: .large)).keyboardShortcut(.cancelAction)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                } else {
                    Button(session.problem == nil ? tr("连接") : tr("重新连接")) { session.connect() }
                        .buttonStyle(ThemeButton(tier: .primary, size: .large)).keyboardShortcut(.defaultAction).accessibilityIdentifier("connect")
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                    Button(tr("编辑")) { ui.editing = server }.buttonStyle(ThemeButton(size: .large))
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .animation(Motion.layout, value: isConnecting)
            .padding(.top, 22)

            if let problem = session.problem { ProblemNote(text: problem).padding(.top, 18) }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(server.facts(workspace.library), id: \.text) { fact in
                    HStack(spacing: 12) {
                        Image(systemName: fact.symbol).foregroundStyle(server.water.colors.ink).frame(width: 22)
                        Text(fact.text).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 11)
                }
            }
            .padding(.vertical, 5)
            .background { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.ink.opacity(0.04)) }
            .frame(maxWidth: 440).padding(.top, 24)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity)
        .task(id: isConnecting) {
            // 只在连接时转，连上或停下就不再动。
            while isConnecting, !Task.isCancelled {
                withAnimation(.linear(duration: 1)) { turns += 1 }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

private struct FluidSession: View {
    let server: Server
    let session: Session
    let space: Namespace.ID
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @State private var room: CGFloat = 0

    private static let entries: [UIState.Panel] = [.health, .forwards, .files]
    private var panel: UIState.Panel? { session.phase == .connected ? ui.panel : nil }

    var body: some View {
        SessionScaffold(server: server, session: session) { isDropping in
            VStack(spacing: 0) {
                header.zIndex(1)
                if session.terminals.count > 1 { FluidTabs(session: session).transition(.move(edge: .top).combined(with: .opacity)) }
                Rectangle().fill(Palette.hairline).frame(height: 1)
                TerminalStage(server: server, session: session, insets: EdgeInsets(top: 12, leading: 18, bottom: 10, trailing: 6))
                    .sessionNotes(server, session, isDropping: isDropping)
                    .overlay(alignment: .topTrailing) { drawer }
                    .clipped()
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
        .transition(.offset(y: 40).combined(with: .opacity))
    }

    private var header: some View {
        HStack(spacing: 10) {
            FluidAvatar(server: server).matchedGeometryEffect(id: "avatar", in: space).frame(width: 36, height: 36)
            ServerHeading(server: server, size: 15, note: session.phase.title).layoutPriority(-1)
            Spacer(minLength: 8)
            Button { session.newTerminal() } label: { Image(systemName: "plus").font(.system(size: 13, weight: .semibold)) }
                .buttonStyle(ThemeButton(tier: .quiet, size: .small, isIcon: true))
                .help(tr("新终端")).accessibilityLabel(tr("新终端")).accessibilityIdentifier("bar.newTerminal")
            dock
        }
        .padding(.leading, 16).padding(.trailing, 12).frame(height: 58)
        .disabled(session.phase != .connected)
    }

    /// 三个入口排在一条槽里，打开哪个，亮的那块就滑到哪个下面。
    private var dock: some View {
        HStack(spacing: 2) {
            ForEach(Self.entries, id: \.self) { entry in
                let isOn = panel == entry
                Button { ui.toggle(entry) } label: {
                    PanelLabel(panel: entry, session: session, isOn: isOn, isWide: room > 760)
                        .font(Typeface.title(13)).foregroundStyle(isOn ? server.water.colors.lit : Palette.ink)
                        .padding(.horizontal, 12).frame(height: 30)
                        .background {
                            if isOn { Capsule().fill(server.water.colors.base.opacity(0.18)).matchedGeometryEffect(id: "dock", in: space) }
                        }
                }
                .buttonStyle(FluidPress())
                .panelEntry(entry, session).fixedSize()
                .background { if entry != .files { OutsideClick.Spared() } }
            }
        }
        .padding(3)
        .background { Capsule().fill(Palette.ink.opacity(0.055)) }
        .animation(Motion.layout, value: panel)
    }

    /// 抽屉从右边推进来。已经开着时换一个，只有里面的内容横着滑，抽屉自己变大变小。
    private var drawer: some View {
        // 和 `FluidTheme.glide` 是同一条弹簧。
        let glide = PanelCurve.spring(response: 0.38, dampingFraction: 0.86)
        func leg(_ distance: @escaping (CGRect) -> CGFloat) -> PanelMotion.Leg {
            .init(pose: { PanelPose(x: distance($0), opacity: 0) }, x: glide, y: glide, opacity: glide)
        }
        let margin: CGFloat = 12
        return LayerPanel(
            shown: panel.map { _ in "drawer" },
            motion: PanelMotion(enter: leg { _ in FluidDrawer.width(panel) + margin * 2 }, leave: leg { $0.width + margin * 2 }),
            insets: EdgeInsets(top: margin, leading: margin, bottom: margin, trailing: margin), clips: true
        ) {
            if let panel {
                let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
                FluidDrawer(panel: panel, server: server, session: session)
                    .clipShape(shape)
                    .background { shape.fill(Palette.card).shadow(color: .black.opacity(0.22), radius: 22, y: 8) }
                    .background { if panel.hidesOnOutsideClick(workspace.library.preferences) { OutsideClick { ui.panel = nil } } }
                    .onExitCommand { ui.panel = nil }
            }
        }
    }
}

/// 抽屉里的内容。从右边的入口换过来，内容就从右边进。
private struct FluidDrawer: View {
    let panel: UIState.Panel
    let server: Server
    let session: Session
    @State private var shown: UIState.Panel
    @State private var isForward = true
    @Environment(\.accessibilityReduceMotion) private var still

    init(panel: UIState.Panel, server: Server, session: Session) {
        self.panel = panel
        self.server = server
        self.session = session
        _shown = State(initialValue: panel)
    }

    private static let order: [UIState.Panel] = [.health, .forwards, .files]
    static func width(_ panel: UIState.Panel?) -> CGFloat { panel == .health ? 340 : 388 }

    var body: some View {
        ZStack(alignment: .top) {
            PanelContent(panel: shown, server: server, session: session).id(shown)
                .transition(.asymmetric(insertion: shift(isForward ? 1 : -1), removal: shift(isForward ? -1 : 1)))
        }
        .frame(width: Self.width(shown))
        .onChange(of: panel) { old, new in
            isForward = (Self.order.firstIndex(of: new) ?? 0) > (Self.order.firstIndex(of: old) ?? 0)
            DispatchQueue.main.async { withAnimation(Motion.layout) { shown = new } }
        }
    }

    private func shift(_ side: CGFloat) -> AnyTransition { still ? .opacity : .offset(x: side * 200).combined(with: .opacity) }
}

/// 终端不止一个时的一排页签，亮的那块跟着滑。
private struct FluidTabs: View {
    let session: Session
    @Namespace private var space
    @Environment(\.water) private var water

    var body: some View {
        HStack(spacing: 2) {
            ForEach(session.terminals) { tab in
                let isActive = session.activeTerminal == tab.id
                Button { session.activeTerminal = tab.id } label: {
                    Text(tr("终端 {0}", tab.number)).font(Typeface.title(12.5)).foregroundStyle(isActive ? water.colors.lit : Palette.inkSoft)
                        .padding(.horizontal, 12).frame(height: 30)
                        .overlay(alignment: .bottom) {
                            if isActive { Capsule().fill(water.colors.base).frame(height: 3).padding(.horizontal, 10).matchedGeometryEffect(id: "tab", in: space) }
                        }
                }
                .buttonStyle(FluidPress())
                .accessibilityIdentifier("bar.terminal.\(tab.number)")
                .contextMenu { Button(tr("关闭终端")) { session.closeTerminal(tab.id) } }
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .animation(Motion.layout, value: session.activeTerminal)
        .animation(Motion.layout, value: session.terminals.map(\.id))
    }
}
