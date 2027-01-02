import SwellCore
import SwiftUI

/// 左侧的服务器。窄的是一列水罐，宽的是带名字和搜索的列表；文件夹在两种样子里都能展开收起。
/// 水位是它现在有多忙，不用点开就看得到全部。
struct StreamRail: View {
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
            .sidebarMenu()
            .dropDestination(for: String.self) { items, _ in library.drop(items, into: nil) }
            tools
        }
        .onChange(of: isWide) { query = "" }
    }

    @ViewBuilder private func line(_ row: OutlineRow) -> some View {
        switch row {
        case .folder(let folder, let depth):
            FolderRow(folder: folder, depth: depth, isWide: isWide)
                .dropDestination(for: String.self) { items, _ in library.drop(items, into: folder.id) }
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
            .contextMenu { FolderMenu(folder: folder) }
            .draggable(folder.id.uuidString)
    }

    private func wide(_ count: Int, _ live: Int) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .heavy)).foregroundStyle(Palette.inkFaint)
                .rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 12)
            Image(systemName: isOpen ? "folder" : "folder.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.inkSoft)
            Text(folder.name).font(Typeface.title(13)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            if live > 0, !isOpen { LiveDot() }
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
                .overlay(alignment: .topTrailing) { if live > 0, !isOpen { LiveDot().padding(5) } }
            Text(folder.name).font(Typeface.title(11, .semibold)).foregroundStyle(Palette.inkSoft).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 82)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background { if depth > 0 { Palette.ink.opacity(0.05) } }
        .contentShape(Rectangle())
    }

    private func toggle() { withAnimation(Motion.bubbleY) { library.toggle(folder) } }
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

    var body: some View {
        Button {
            workspace.selection = server.id
            pokes += 1
        } label: {
            HStack(spacing: 9) {
                Vessel(
                    size: 30, paint: .init(server.water), level: session.fill, letter: server.initial, isSelected: isSelected,
                    beat: pokes, strength: session.stir)
                VStack(alignment: .leading, spacing: 1) {
                    Text(server.title).font(Typeface.title(13, isSelected ? .bold : .semibold)).lineLimit(1).truncationMode(.middle)
                    if !place.isEmpty { Text(place).font(Typeface.body(10.5)).foregroundStyle(Palette.inkSoft).lineLimit(1).truncationMode(.middle) }
                }
                Spacer(minLength: 0)
                if !isHovering { TerminalCount(session: session) }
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
            if session.isLive, isHovering {
                Button { session.disconnect() } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .black)) }
                    .buttonStyle(.quiet).help(tr("断开连接")).accessibilityLabel(tr("断开连接")).padding(.trailing, 12)
            }
        }
        .onHover { isHovering = $0 }
        .contextMenu { ServerMenu(server: server, session: session) }
        .draggable(server.id.uuidString)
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

    var body: some View {
        Button(action: select) {
            VStack(spacing: 5) {
                Vessel(
                    size: 52, paint: .init(server.water), level: session.fill, letter: server.initial, isSelected: isSelected,
                    beat: pokes, strength: session.stir)
                    .overlay(alignment: .bottomTrailing) { TerminalCount(session: session).background { Capsule().fill(Palette.card) }.offset(x: 5, y: 3) }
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
        if session.isLive, isHovering {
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

    /// 碰一下晃多厉害：越忙越不平静。
    var stir: CGFloat {
        if phase == .connecting { return 1.3 }
        return 0.22 + 0.7 * CGFloat(health.sample?.cpu ?? 0)
    }
}
