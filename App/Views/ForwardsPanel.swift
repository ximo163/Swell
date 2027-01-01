import SwellCore
import SwiftUI

struct ForwardsPanel: View {
    let server: Server
    let session: Session
    @Environment(Workspace.self) private var workspace

    @State private var kind = Forward.Kind.local
    @State private var listen = ""
    @State private var host = "127.0.0.1"
    @State private var target = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHeader(title: tr("端口转发")) { EmptyView() }
            // 规则少时面板就短，多到放不下才滚动。
            ViewThatFits(in: .vertical) {
                rules
                ScrollView { rules }
            }
            editor
        }
    }

    private var rules: some View {
        VStack(alignment: .leading, spacing: 8) {
            if server.forwards.isEmpty {
                Text(tr("还没有规则。比如把服务器上的数据库端口接到本机来用。")).foregroundStyle(Palette.inkSoft)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8).padding(.vertical, 6)
            }
            ForEach(server.forwards) { rule in
                ForwardRow(
                    rule: rule, state: session.forwardState(rule.id), toggle: { toggle(rule, $0) }, remove: { remove(rule) }
                )
                .transition(.scale(scale: 0.9, anchor: .top).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            SegmentedChoice(
                options: [(.local, tr("本机")), (.remote, tr("服务器")), (.dynamic, tr("SOCKS 代理"))], selection: $kind)
            Text(explanation).font(Typeface.body(11.5)).foregroundStyle(Palette.inkSoft).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                TextField(tr("端口"), text: $listen).insetField().frame(width: 68).accessibilityIdentifier("forward.listen")
                if kind != .dynamic {
                    Image(systemName: "arrow.right").foregroundStyle(Palette.inkFaint)
                    TextField(tr("目标地址"), text: $host).insetField().accessibilityIdentifier("forward.host")
                    TextField(tr("端口"), text: $target).insetField().frame(width: 68).accessibilityIdentifier("forward.target")
                } else {
                    Spacer()
                }
            }
            .animation(Motion.layout, value: kind)
            HStack {
                if let problem { Text(problem).font(Typeface.body(11.5)).foregroundStyle(Palette.strained) }
                Spacer()
                Button(tr("添加并打开")) { add() }.buttonStyle(.primary).accessibilityIdentifier("forward.add")
            }
        }
        .padding(16)
        .background { Palette.well }
    }

    private var explanation: String {
        switch kind {
        case .local: tr("访问本机的端口，就等于从服务器上访问目标地址。")
        case .remote: tr("访问服务器的端口，就等于从本机访问目标地址。")
        case .dynamic: tr("在本机开一个 SOCKS5 代理，流量从服务器出去。")
        }
    }

    private func add() {
        let rule = Forward(
            kind: kind, listenPort: Int(listen) ?? 0, targetHost: host.trimmingCharacters(in: .whitespaces), targetPort: Int(target) ?? 0)
        problem = rule.problems.first
        guard problem == nil else { return }
        update { $0.append(rule) }
        listen = ""
        target = ""
        Task { await session.setForward(rule, on: true) }
    }

    private func toggle(_ rule: Forward, _ on: Bool) {
        update { rules in
            if let index = rules.firstIndex(where: { $0.id == rule.id }) { rules[index].enabled = on }
        }
        Task { await session.setForward(rule, on: on) }
    }

    private func remove(_ rule: Forward) {
        Task { await session.setForward(rule, on: false) }
        update { $0.removeAll { $0.id == rule.id } }
    }

    private func update(_ change: (inout [Forward]) -> Void) {
        guard var current = workspace.library.server(server.id) else { return }
        change(&current.forwards)
        withAnimation(Motion.bubbleY) { workspace.library.save(current) }
    }
}

private struct ForwardRow: View {
    let rule: Forward
    let state: ForwardState
    let toggle: (Bool) -> Void
    let remove: () -> Void
    @State private var isHovering = false

    private var isOn: Bool { state == .on || state == .starting }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(source).font(Typeface.figure(14, .bold))
                    Text(destination).font(Typeface.body(11.5)).foregroundStyle(Palette.inkSoft).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if isHovering {
                    Button(action: remove) { Image(systemName: "trash").font(.system(size: 11)) }
                        .buttonStyle(.quiet).help(tr("删除")).accessibilityLabel(tr("删除"))
                }
                Toggle("", isOn: Binding(get: { isOn }, set: toggle)).toggleStyle(JellyToggle())
                    .accessibilityLabel(source).accessibilityIdentifier("forward.\(rule.listenPort)")
            }
            if case .failed(let reason) = state {
                Text(reason).font(Typeface.body(11.5)).foregroundStyle(Palette.strained).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.ink.opacity(isHovering ? 0.09 : 0.045)) }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .animation(Motion.settle, value: isHovering)
    }

    private var source: String {
        rule.kind == .remote ? tr("服务器 {0}", rule.listenPort) : tr("本机 {0}", rule.listenPort)
    }

    private var destination: String {
        switch rule.kind {
        case .local: tr("→ 服务器那边的 {0}", "\(rule.targetHost):\(rule.targetPort)")
        case .remote: tr("→ 本机这边的 {0}", "\(rule.targetHost):\(rule.targetPort)")
        case .dynamic: tr("SOCKS5 代理")
        }
    }
}
