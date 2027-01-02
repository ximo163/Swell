import SwellCore
import SwiftUI

// 和服务器列表有关、各主题共用的东西：右键菜单、状态怎么说、怎么放进文件夹。

// MARK: - 右键菜单

struct ServerMenu: View {
    let server: Server
    let session: Session
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui

    var body: some View {
        if session.phase == .connected {
            Button(tr("新终端")) {
                workspace.selection = server.id
                session.newTerminal()
            }
        }
        if session.isLive {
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

/// 在服务器列表的空白处按右键。
private struct SidebarMenu: ViewModifier {
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui

    func body(content: Content) -> some View {
        content.contentShape(Rectangle()).contextMenu {
            Button(tr("新建服务器")) { ui.newServer(in: workspace) }
            Button(tr("新建文件夹")) { ui.naming = .init() }
        }
    }
}

extension View {
    func sidebarMenu() -> some View { modifier(SidebarMenu()) }
}

struct FolderMenu: View {
    let folder: SwellCore.Folder
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui

    private var library: ServerLibrary { workspace.library }

    var body: some View {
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
            ) { [ui, library] in ui.remove(folder.id) { library.removeFolder(folder.id) } }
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

    /// 展开或收起。
    func toggle(_ folder: SwellCore.Folder) {
        var changed = folder
        changed.isCollapsed = folder.isCollapsed != true
        save(changed)
    }

    /// 里面有没有连着的服务器。
    func hasLive(in folder: SwellCore.Folder, _ workspace: Workspace) -> Bool {
        allServers(in: folder.id).contains { workspace.session($0.id).phase == .connected }
    }

    /// 把拖过来的服务器或文件夹放进去。
    func drop(_ items: [String], into folder: UUID?) -> Bool {
        let ids = items.compactMap(UUID.init(uuidString:))
        withAnimation(Motion.bubbleY) { for id in ids { move(id, into: folder) } }
        return !ids.isEmpty
    }
}

// MARK: - 一台服务器怎么说

extension Server {
    /// 图形上的那个字。
    var initial: String { String(title.prefix(1)).uppercased() }

    /// 侧栏的悬停提示。用户关掉了悬停显示地址，这里也不显示。
    func tip(_ preferences: Preferences) -> String { preferences.hoversAddress ? "\(title)\n\(subtitle)" : title }

    /// 连接前给用户看的几条：怎么登录、走哪条线路、会打开几条转发。
    @MainActor func facts(_ library: ServerLibrary) -> [(symbol: String, text: String)] {
        var facts: [(String, String)] = []
        switch login.method {
        case .automatic: facts.append(("key.fill", tr("用这台 Mac 上的 SSH 密钥登录，不行再问密码")))
        case .password: facts.append(("ellipsis.rectangle.fill", login.password.isEmpty ? tr("用密码登录，连接时再问") : tr("用保存的密码登录")))
        case .key: facts.append(("key.fill", tr("用密钥 {0} 登录", (login.keyPath as NSString).lastPathComponent)))
        }
        let sign = "arrow.triangle.turn.up.right.diamond.fill"
        let proxy = "\(route.host):\(route.port ?? 0)"
        switch route.kind {
        case .direct: break
        case .socks5: facts.append((sign, tr("经 SOCKS5 代理 {0}", proxy)))
        case .http: facts.append((sign, tr("经 HTTP 代理 {0}", proxy)))
        case .jump: facts.append((sign, tr("经跳板机 {0}", library.server(route.jumpID)?.title ?? tr("（已删除）"))))
        }
        let count = forwards.filter(\.enabled).count
        if count > 0 { facts.append(("arrow.left.arrow.right", tr("连接后打开 {0} 条端口转发", count))) }
        return facts
    }
}

extension Session {
    var isLive: Bool { phase == .connected || phase == .connecting }
    /// 显示终端，而不是连接前的那一页。断线后终端还在。
    var showsTerminal: Bool { phase == .connected || !terminals.isEmpty }

    /// 没连上或者断线的原因。
    var problem: String? {
        switch phase {
        case .failed(let text), .lost(let text): text
        case .idle, .connecting, .connected: nil
        }
    }

    /// 要提醒用户的：断线了，或者健康有问题。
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
        ) { [weak self] in self?.remove(server.id) { workspace.removeServer(server.id) } }
    }
}

/// 同一台开了几个终端。只有一个时不写。
struct TerminalCount: View {
    let session: Session

    var body: some View {
        let count = session.terminals.count
        if count > 1 {
            Text("\(count)").font(Typeface.figure(10.5, .bold)).foregroundStyle(Palette.inkSoft)
                .padding(.horizontal, 5).frame(minWidth: 17, minHeight: 16)
                .background { Capsule().fill(Palette.ink.opacity(0.1)) }
                .help(tr("{0} 个终端", count))
        }
    }
}

/// 连着的标记。
struct LiveDot: View {
    var body: some View { Circle().fill(Palette.calm).frame(width: 8, height: 8).accessibilityLabel(tr("已连接")) }
}

/// 没连上时说明原因的那一块。
struct ProblemNote: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.strained)
            Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .font(Typeface.body(12.5, .medium))
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background { RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(Palette.card) }
        .frame(maxWidth: 480)
        .nudge(text, amount: 0.07)
        .accessibilityIdentifier("problem")
    }
}
