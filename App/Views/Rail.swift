import SwellCore
import SwiftUI

/// 左侧的服务器。窄的是一列水罐，宽的是带名字和搜索的列表；文件夹在两种样子里都能展开收起。
/// 水位是它现在有多忙，不用点开就看得到全部。
struct Rail: View {
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @State private var query = ""

    private var library: ServerLibrary { workspace.library }
    private var isWide: Bool { library.isSidebarWide }

    static func width(isWide: Bool) -> CGFloat { isWide ? 216 : 92 }

    var body: some View {
        VStack(spacing: 0) {
            // 让出红绿灯的位置，这一条也是拖动窗口的地方。
            Color.clear.frame(height: 42)
            if isWide { search }
            ScrollView {
                LazyVStack(spacing: isWide ? 2 : 0) {
                    if isWide, !query.isEmpty {
                        let found = library.search(query)
                        ForEach(found) { WideServer(server: $0, session: workspace.session($0.id), depth: 0, place: library.path(of: $0.folderID)) }
                        if found.isEmpty { Text(tr("没有找到")).foregroundStyle(Palette.inkSoft).padding(.top, 20) }
                    } else {
                        ForEach(library.outline) { row in
                            line(row).transition(.scale(scale: 0.3).combined(with: .opacity))
                        }
                    }
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .animation(Motion.bubbleY, value: library.outline.map(\.id))
            }
            .scrollIndicators(.never)
            .dropDestination(for: String.self) { items, _ in move(items, into: nil) }
            tools
        }
        .onChange(of: isWide) { query = "" }
    }

    @ViewBuilder private func line(_ row: OutlineRow) -> some View {
        switch row {
        case .folder(let folder, let depth):
            FolderRow(folder: folder, depth: depth, isWide: isWide)
                .dropDestination(for: String.self) { items, _ in move(items, into: folder.id) }
        case .server(let server, let depth):
            if isWide {
                WideServer(server: server, session: workspace.session(server.id), depth: depth, place: "")
            } else {
                RailItem(server: server, session: workspace.session(server.id), isSelected: workspace.selection == server.id)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity)
                    // 文件夹里的垫一层底色，看得出从哪里到哪里。
                    .background { if depth > 0 { Palette.ink.opacity(0.05) } }
            }
        }
    }

    private func move(_ items: [String], into folder: UUID?) -> Bool {
        let ids = items.compactMap(UUID.init(uuidString:))
        withAnimation(Motion.bubbleY) { for id in ids { library.move(id, into: folder) } }
        return !ids.isEmpty
    }

    private var search: some View {
        TextField(tr("搜索名称或地址"), text: $query).insetField(Typeface.body(12.5)).accessibilityIdentifier("sidebar.search")
            .onExitCommand { query = "" }
            .padding(.horizontal, 12).padding(.bottom, 4)
    }

    /// 一直在最下面，服务器再多也不用滚到底去找。
    private var tools: some View {
        let layout = isWide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
        return layout {
            Button { ui.newServer(in: workspace) } label: { Image(systemName: "plus").font(.system(size: 14, weight: .heavy)) }
                .buttonStyle(.secondary)
                .help(tr("新建服务器")).accessibilityLabel(tr("新建服务器")).accessibilityIdentifier("sidebar.new")
            if isWide {
                Button { ui.naming = .init() } label: { Image(systemName: "folder.badge.plus").font(.system(size: 13, weight: .bold)) }
                    .buttonStyle(.secondary)
                    .help(tr("新建文件夹")).accessibilityLabel(tr("新建文件夹")).accessibilityIdentifier("sidebar.newFolder")
                Spacer(minLength: 0)
            }
            Button {
                withAnimation(Motion.layout) { library.setPreferences { $0.widensSidebar = !isWide } }
            } label: {
                Image(systemName: isWide ? "chevron.left.2" : "chevron.right.2").font(.system(size: 11, weight: .bold))
            }
            .buttonStyle(.quiet)
            .help(isWide ? tr("收窄侧栏") : tr("展开侧栏")).accessibilityLabel(isWide ? tr("收窄侧栏") : tr("展开侧栏"))
            .accessibilityIdentifier("sidebar.width")
        }
        .disabled(library.state != .ready)
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 12)
    }
}

extension ServerLibrary {
    /// 没自己选过宽窄时，有文件夹就用宽的。
    var isSidebarWide: Bool { preferences.widensSidebar ?? !folders.isEmpty }
}

// MARK: - 文件夹

private struct FolderRow: View {
    let folder: SwellCore.Folder
    let depth: Int
    let isWide: Bool
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @State private var isHovering = false

    private var library: ServerLibrary { workspace.library }
    private var isOpen: Bool { folder.isCollapsed != true }

    var body: some View {
        let servers = library.allServers(in: folder.id)
        let amount = tr("{0} 台", servers.count)
        let live = servers.filter { workspace.session($0.id).phase == .connected }.count
        Button(action: toggle) { if isWide { wide(servers.count, live) } else { narrow(servers.count, live) } }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .help(library.path(of: folder.id))
            .accessibilityLabel("\(folder.name), \(amount)").accessibilityIdentifier("folder.\(folder.name)")
            .contextMenu { menu }
            .draggable(folder.id.uuidString)
    }

    private func wide(_ count: Int, _ live: Int) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .heavy)).foregroundStyle(Palette.inkFaint)
                .rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 12)
            Image(systemName: isOpen ? "folder" : "folder.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.inkSoft)
            Text(folder.name).font(Typeface.title(13)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            if live > 0, !isOpen { dot }
            Text("\(count)").font(Typeface.figure(11)).foregroundStyle(Palette.inkFaint)
        }
        .padding(.leading, 8 + CGFloat(depth) * 14).padding(.trailing, 10)
        .frame(height: 32)
        .background { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Palette.ink.opacity(isHovering ? 0.07 : 0)) }
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
    }

    private func narrow(_ count: Int, _ live: Int) -> some View {
        VStack(spacing: 4) {
            Image(systemName: isOpen ? "folder" : "folder.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(Palette.inkSoft)
                .frame(width: 52, height: 40)
                .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.ink.opacity(isHovering ? 0.12 : 0.07)) }
                .overlay(alignment: .topTrailing) { if live > 0, !isOpen { dot.padding(5) } }
            Text(folder.name).font(Typeface.title(11, .semibold)).foregroundStyle(Palette.inkSoft).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 82)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background { if depth > 0 { Palette.ink.opacity(0.05) } }
        .contentShape(Rectangle())
    }

    /// 收起来的文件夹里有连着的服务器。
    private var dot: some View { Circle().fill(Palette.calm).frame(width: 8, height: 8).accessibilityLabel(tr("已连接")) }

    private func toggle() {
        var changed = folder
        changed.isCollapsed = isOpen
        withAnimation(Motion.bubbleY) { library.save(changed) }
    }

    @ViewBuilder private var menu: some View {
        Button(tr("新建服务器")) { ui.newServer(in: workspace, folder: folder.id) }
        Button(tr("新建文件夹")) { ui.naming = .init(parentID: folder.id) }
        Divider()
        Button(tr("改名…")) { ui.naming = .init(id: folder.id, name: folder.name) }
        Menu(tr("移到文件夹")) {
            PlaceButtons(isHere: { folder.parentID == $0 }, canGo: { library.canMove(folder.id, into: $0) }) { library.move(folder.id, into: $0) }
        }
        Button(tr("上移")) { library.move(folder.id, by: -1) }
        Button(tr("下移")) { library.move(folder.id, by: 1) }
        Divider()
        Button(tr("删除…"), role: .destructive) {
            ui.confirmation = .init(
                title: tr("删除文件夹「{0}」？", folder.name), message: tr("里面的服务器不会删掉，会移到上一层。"), action: tr("删除")
            ) { library.removeFolder(folder.id) }
        }
    }
}

/// “移到文件夹”菜单里的每一处。
private struct PlaceButtons: View {
    let isHere: (UUID?) -> Bool
    var canGo: (UUID) -> Bool = { _ in true }
    let go: (UUID?) -> Void
    @Environment(Workspace.self) private var workspace

    var body: some View {
        Button(tr("最外层")) { go(nil) }.disabled(isHere(nil))
        ForEach(workspace.library.places) { place in
            Button(workspace.library.path(of: place.id)) { go(place.id) }.disabled(isHere(place.id) || !canGo(place.id))
        }
    }
}

extension ServerLibrary {
    /// 全部文件夹，按完整路径排，给菜单和下拉框用。
    var places: [SwellCore.Folder] { folders.sorted { path(of: $0.id).localizedStandardCompare(path(of: $1.id)) == .orderedAscending } }
}

// MARK: - 服务器

/// 宽列表里的一行。
private struct WideServer: View {
    let server: Server
    let session: Session
    let depth: Int
    /// 搜索时写明在哪个文件夹里。
    let place: String
    @Environment(Workspace.self) private var workspace
    @State private var isHovering = false
    @State private var pokes = 0

    private var isSelected: Bool { workspace.selection == server.id }
    private var isLive: Bool { session.phase == .connected || session.phase == .connecting }

    var body: some View {
        Button {
            workspace.selection = server.id
            pokes += 1
        } label: {
            HStack(spacing: 9) {
                Vessel(
                    size: 30, paint: .init(server.water), level: session.fill, letter: server.initial, isSelected: isSelected,
                    beat: session.health.beat + pokes, strength: session.stir)
                VStack(alignment: .leading, spacing: 1) {
                    Text(server.title).font(Typeface.title(13, isSelected ? .bold : .semibold)).lineLimit(1).truncationMode(.middle)
                    if !place.isEmpty { Text(place).font(Typeface.body(10.5)).foregroundStyle(Palette.inkSoft).lineLimit(1).truncationMode(.middle) }
                }
                Spacer(minLength: 0)
                if let mark = session.mark, !isHovering {
                    Image(systemName: mark.symbol).font(.system(size: 8, weight: .black)).foregroundStyle(Palette.onStatus)
                        .frame(width: 16, height: 16).background { Circle().fill(mark.color) }.accessibilityHidden(true)
                }
            }
            .padding(.leading, 8 + CGFloat(depth) * 14).padding(.trailing, 10)
            .frame(height: 42)
            .background {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(isSelected ? Palette.card.opacity(0.75) : Palette.ink.opacity(isHovering ? 0.06 : 0))
            }
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(VesselButton())
        .simultaneousGesture(TapGesture(count: 2).onEnded { session.connect() })
        .help(server.tip(workspace.library.preferences))
        .accessibilityLabel("\(server.title), \(session.phase.title)").accessibilityIdentifier("server.\(server.title)")
        .overlay(alignment: .trailing) {
            if isLive, isHovering {
                Button { session.disconnect() } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .black)) }
                    .buttonStyle(.quiet).help(tr("断开连接")).accessibilityLabel(tr("断开连接")).padding(.trailing, 12)
            }
        }
        .onHover { isHovering = $0 }
        .contextMenu { ServerMenu(server: server, session: session) }
        .draggable(server.id.uuidString)
    }
}

extension Server {
    /// 侧栏的悬停提示。用户关掉了悬停显示地址，这里也不显示。
    func tip(_ preferences: Preferences) -> String { preferences.hoversAddress ? "\(title)\n\(subtitle)" : title }
}

/// 右键菜单，宽窄两种样子共用。
private struct ServerMenu: View {
    let server: Server
    let session: Session
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui

    var body: some View {
        if session.phase == .connected || session.phase == .connecting {
            Button(tr("断开连接")) { session.disconnect() }
        } else {
            Button(tr("连接")) {
                workspace.selection = server.id
                session.connect()
            }
        }
        Button(tr("编辑…")) { ui.editing = server }
        Button(tr("复制一份")) {
            var copy = server
            copy.id = UUID()
            copy.name = tr("{0} 副本", server.title)
            copy.tint = Tint.suggestion(for: workspace.library.servers)
            workspace.library.save(copy)
        }
        Divider()
        Menu(tr("移到文件夹")) {
            PlaceButtons(isHere: { server.folderID == $0 }) { workspace.library.move(server.id, into: $0) }
            Divider()
            Button(tr("新建文件夹…")) { ui.naming = .init(server: server.id) }
        }
        Button(tr("上移")) { workspace.library.move(server.id, by: -1) }
        Button(tr("下移")) { workspace.library.move(server.id, by: 1) }
        Divider()
        Button(tr("删除…"), role: .destructive) { ui.confirmRemoval(of: server, in: workspace) }
    }
}

/// 窄侧栏里的一只罐子。
private struct RailItem: View {
    let server: Server
    let session: Session
    let isSelected: Bool
    @Environment(Workspace.self) private var workspace
    @State private var isHovering = false
    @State private var pokes = 0

    private var isLive: Bool { session.phase == .connected || session.phase == .connecting }

    var body: some View {
        Button(action: select) {
            VStack(spacing: 5) {
                Vessel(
                    size: 52, paint: .init(server.water), level: session.fill, letter: server.initial, isSelected: isSelected,
                    beat: session.health.beat + pokes, strength: session.stir)
                Text(server.title)
                    .font(Typeface.title(11, isSelected ? .bold : .semibold))
                    .foregroundStyle(isSelected ? Palette.ink : Palette.inkSoft)
                    .lineLimit(1).truncationMode(.middle).frame(maxWidth: 82)
            }
            .padding(.vertical, 3)
            .frame(width: 86)
        }
        .buttonStyle(VesselButton())
        .simultaneousGesture(TapGesture(count: 2).onEnded { session.connect() })
        .help(server.tip(workspace.library.preferences))
        .accessibilityLabel("\(server.title), \(session.phase.title)")
        .accessibilityIdentifier("server.\(server.title)")
        .overlay(alignment: .top) {
            HStack {
                close
                Spacer()
                badge
            }
            .frame(width: 70).offset(y: -3)
        }
        .onHover { isHovering = $0 }
        .contextMenu { ServerMenu(server: server, session: session) }
        .draggable(server.id.uuidString)
        .task(id: session.phase) {
            while session.phase == .connecting, !Task.isCancelled {
                pokes += 1
                try? await Task.sleep(for: .milliseconds(800))
            }
        }
    }

    private func select() {
        workspace.selection = server.id
        pokes += 1
    }

    /// 健康有问题或者断了线，右上角冒一个小标记。
    @ViewBuilder private var badge: some View {
        if let mark = session.mark {
            Image(systemName: mark.symbol)
                .font(.system(size: 9, weight: .black)).foregroundStyle(Palette.onStatus)
                .frame(width: 18, height: 18)
                .background { Circle().fill(mark.color) }
                .padding(2)
                .background { Circle().fill(Palette.card) }
                .nudge(mark.symbol, amount: 0.5)
                .transition(.scale.animation(Motion.leading))
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var close: some View {
        if isLive, isHovering {
            Button { session.disconnect() } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .black)).foregroundStyle(Palette.inkSoft)
                    .frame(width: 20, height: 20)
                    .background { Circle().fill(Palette.card).shadow(color: .black.opacity(0.25), radius: 2, y: 1) }
            }
            .buttonStyle(.plain).help(tr("断开连接")).accessibilityLabel(tr("断开连接"))
            .transition(.scale.animation(Motion.leading))
        }
    }
}

extension Server {
    /// 罐子上的那个字。
    var initial: String { String(title.prefix(1)).uppercased() }
}

extension Session.Phase {
    var title: String {
        switch self {
        case .idle: tr("未连接")
        case .connecting: tr("正在连接")
        case .connected: tr("已连接")
        case .failed: tr("连接失败")
        case .lost: tr("连接断开了")
        }
    }
}

extension HealthSample {
    func value(of metric: HealthMetric) -> Double? {
        switch metric {
        case .cpu: cpu
        case .memory: memory
        case .disk: disk
        }
    }
}

extension Session {
    /// 罐子里的水位。平时看 CPU，哪一项吃紧就看哪一项；没连时只有浅浅一层。
    var fill: Double {
        switch phase {
        case .idle, .failed, .lost: return 0.15
        case .connecting: return 0.5
        case .connected:
            guard let sample = health.sample else { return 0.3 }
            return 0.2 + 0.68 * (sample.value(of: sample.concern ?? .cpu) ?? 0)
        }
    }

    /// 每次采样水晃多厉害：越忙越不平静。
    var stir: CGFloat {
        if phase == .connecting { return 1.3 }
        return 0.22 + 0.7 * CGFloat(health.sample?.cpu ?? 0)
    }

    var mark: (symbol: String, color: Color)? {
        switch phase {
        case .failed, .lost: return ("xmark", Palette.strained)
        case .connected:
            guard let level = health.sample?.level, level > .calm else { return nil }
            return ("exclamationmark", Palette.level(level))
        case .idle, .connecting: return nil
        }
    }
}

extension UIState {
    func newServer(in workspace: Workspace, folder: UUID? = nil) {
        editing = Server(tint: Tint.suggestion(for: workspace.library.servers), folderID: folder)
    }

    func confirmRemoval(of server: Server, in workspace: Workspace) {
        let users = workspace.library.dependents(of: server.id).map(\.title)
        confirmation = Confirmation(
            title: tr("删除「{0}」？", server.title),
            message: users.isEmpty
                ? tr("保存的地址、密码和转发规则会一起删掉，不能恢复。")
                : tr("{0} 正用它当跳板机，删掉后要重新选线路。", users.joined(separator: tr("、"))),
            action: tr("删除")
        ) { workspace.removeServer(server.id) }
    }
}
