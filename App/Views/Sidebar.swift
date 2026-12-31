import SwellCore
import SwiftUI

struct Sidebar: View {
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui

    private static let rowHeight: CGFloat = 48

    var body: some View {
        VStack(spacing: 0) {
            // 让出红绿灯的位置，这一条也是拖动窗口的地方。
            Color.clear.frame(height: 46)
            ScrollView {
                ZStack(alignment: .top) {
                    highlight
                    VStack(spacing: 0) {
                        ForEach(workspace.library.servers) { server in
                            SidebarRow(server: server, session: workspace.session(server.id), isSelected: workspace.selection == server.id)
                                .frame(height: Self.rowHeight)
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            .scrollIndicators(.never)
            HStack {
                Button { ui.editing = Server() } label: { Label(tr("新建服务器"), systemImage: "plus") }
                    .buttonStyle(.quiet).disabled(workspace.library.state != .ready).accessibilityIdentifier("sidebar.new")
                Spacer()
            }
            .padding(10)
        }
    }

    /// 选中底板只有一块，切换时滑过去，到位后晃一下。
    @ViewBuilder private var highlight: some View {
        if let index = workspace.library.servers.firstIndex(where: { $0.id == workspace.selection }) {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Palette.stone)
                .shadow(color: Palette.shadow.opacity(0.08), radius: 4, y: 2)
                .frame(height: Self.rowHeight - 4)
                .padding(.vertical, 2)
                .nudge(index, amount: 0.16)
                .offset(y: CGFloat(index) * Self.rowHeight)
                .animation(Motion.glide, value: index)
        }
    }
}

private struct SidebarRow: View {
    let server: Server
    let session: Session
    let isSelected: Bool
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @State private var isHovering = false

    private var isLive: Bool { session.phase == .connected || session.phase == .connecting }

    var body: some View {
        HStack(spacing: 10) {
            Droplet(session: session).frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(server.title).font(Typeface.title(13, isSelected ? .semibold : .medium)).foregroundStyle(Palette.ink)
                Text(server.subtitle).font(Typeface.body(11)).foregroundStyle(Palette.inkFaint)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if isLive, isHovering {
                Button { session.disconnect() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.quiet).help(tr("断开连接")).accessibilityLabel(tr("断开连接"))
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .gesture(TapGesture(count: 2).onEnded { session.connect() })
        .simultaneousGesture(TapGesture().onEnded { workspace.selection = server.id })
        .contextMenu {
            if isLive {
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
                workspace.library.save(copy)
            }
            Divider()
            Button(tr("上移")) { workspace.library.move(server.id, by: -1) }
            Button(tr("下移")) { workspace.library.move(server.id, by: 1) }
            Divider()
            Button(tr("删除…"), role: .destructive) { ui.confirmRemoval(of: server, in: workspace) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("server.\(server.title)")
    }
}

extension UIState {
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

/// 名字前面的水滴：空心是没连，荡着波纹是正在连，实心是连着；健康有问题时变色。
struct Droplet: View {
    let session: Session

    var body: some View {
        ZStack {
            if session.phase == .connecting { Ripples(color: Palette.accent).frame(width: 30, height: 30) }
            Circle().fill(fill).frame(width: 8, height: 8)
            Circle().strokeBorder(stroke, lineWidth: 1.5).frame(width: 8, height: 8)
        }
        .frame(width: 14, height: 14)
        .nudge(session.phase, amount: 0.7)
        .animation(Motion.settle, value: session.phase)
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    private var tint: Color {
        switch session.phase {
        case .idle: Palette.inkFaint
        case .connecting: Palette.accent
        case .connected: Palette.level(session.health.sample?.level ?? .calm)
        case .failed, .lost: Palette.strained
        }
    }
    private var fill: Color { session.phase == .connected ? tint : .clear }
    private var stroke: Color { session.phase == .idle ? tint.opacity(0.6) : tint }

    private var label: String {
        switch session.phase {
        case .idle: tr("未连接")
        case .connecting: tr("正在连接")
        case .connected: tr("已连接")
        case .failed: tr("连接失败")
        case .lost: tr("连接断开了")
        }
    }
}

extension Palette {
    static func level(_ level: HealthLevel) -> Color {
        switch level {
        case .calm: calm
        case .busy: busy
        case .strained: strained
        }
    }
}

/// 一圈圈荡开并变淡的波纹。
struct Ripples: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { timeline in
            Canvas { context, size in
                let time = timeline.date.timeIntervalSinceReferenceDate
                for ring in 0..<2 {
                    let progress = still ? 0.6 : (time / 1.5 + Double(ring) / 2).truncatingRemainder(dividingBy: 1)
                    // 越往外走得越慢，也越淡。
                    let radius = size.width / 2 * (1 - exp(-3 * progress))
                    let box = CGRect(x: size.width / 2 - radius, y: size.height / 2 - radius, width: radius * 2, height: radius * 2)
                    context.stroke(Path(ellipseIn: box), with: .color(color.opacity(0.75 * pow(1 - progress, 1.6))), lineWidth: 1.4)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
