import SwellCore
import SwiftUI

/// 左侧一列水罐，一只就是一台服务器。水位是它现在有多忙，不用点开就看得到全部。
struct Rail: View {
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui

    static let width: CGFloat = 92

    var body: some View {
        VStack(spacing: 0) {
            // 让出红绿灯的位置，这一条也是拖动窗口的地方。
            Color.clear.frame(height: 42)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(workspace.library.servers) { server in
                        RailItem(server: server, session: workspace.session(server.id), isSelected: workspace.selection == server.id)
                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                    }
                    Button { ui.newServer(in: workspace) } label: { Image(systemName: "plus").font(.system(size: 14, weight: .heavy)) }
                        .buttonStyle(.secondary).disabled(workspace.library.state != .ready)
                        .help(tr("新建服务器")).accessibilityLabel(tr("新建服务器")).accessibilityIdentifier("sidebar.new")
                        .padding(.top, 6)
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .animation(Motion.bubbleY, value: workspace.library.servers.map(\.id))
            }
            .scrollIndicators(.never)
        }
    }
}

private struct RailItem: View {
    let server: Server
    let session: Session
    let isSelected: Bool
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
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
        .help("\(server.title)\n\(server.subtitle)")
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
        .contextMenu { menu }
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

    @ViewBuilder private var menu: some View {
        if isLive {
            Button(tr("断开连接")) { session.disconnect() }
        } else {
            Button(tr("连接")) {
                select()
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
        Button(tr("上移")) { workspace.library.move(server.id, by: -1) }
        Button(tr("下移")) { workspace.library.move(server.id, by: 1) }
        Divider()
        Button(tr("删除…"), role: .destructive) { ui.confirmRemoval(of: server, in: workspace) }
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
    func newServer(in workspace: Workspace) { editing = Server(tint: Tint.suggestion(for: workspace.library.servers)) }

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
