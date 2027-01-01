import AppKit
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
    @State private var isAdding = false

    private var forwards: Forwarder { session.forwards }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHeader(title: tr("端口转发")) {
                if !server.forwards.isEmpty {
                    Button { withAnimation(Motion.layout) { isAdding.toggle() } } label: {
                        Image(systemName: "plus").font(.system(size: 11, weight: .heavy))
                    }
                    .buttonStyle(.toggle(isAdding, size: .small)).help(tr("添加规则")).accessibilityLabel(tr("添加规则"))
                    .accessibilityIdentifier("forward.new")
                }
            }
            summary
            // 规则少时面板就短，多到放不下才滚动。
            ViewThatFits(in: .vertical) {
                rules
                ScrollView { rules }
            }
            // 已经有规则时把表单收起来，地方留给状态。
            if isAdding || server.forwards.isEmpty { editor.transition(.opacity) }
        }
        .task { await forwards.recheck() }
    }

    /// 先说总数：几条通了，几条没成。
    @ViewBuilder private var summary: some View {
        let lines = forwards.summary
        if !lines.isEmpty || session.terminals.count > 1 {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    ForEach(lines, id: \.mark) { line in
                        Label(line.text, systemImage: line.mark.symbol).foregroundStyle(line.mark.color)
                    }
                }
                .font(Typeface.body(12.5, .semibold)).lineLimit(1)
                .accessibilityElement(children: .combine).accessibilityIdentifier("forwards.summary")
                if session.terminals.count > 1 {
                    Text(tr("这台服务器的 {0} 个终端共用这些转发，多开几个不会抢端口。", session.terminals.count))
                        .font(Typeface.body(11.5)).foregroundStyle(Palette.inkSoft).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("forwards.shared")
                }
            }
            .padding(.horizontal, 18).padding(.top, 8)
            .animation(Motion.layout, value: lines.map(\.text))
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
                    rule: rule, state: forwards.state(rule.id), toggle: { toggle(rule, $0) }, remove: { remove(rule) },
                    retry: { Task { await forwards.retry(rule) } }, takeOver: { Task { await forwards.takeOver(rule) } }
                )
                .transition(.scale(scale: 0.9, anchor: .top).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .animation(Motion.layout, value: server.forwards.map { forwards.state($0.id) })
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
        isAdding = false
        Task { await forwards.open(rule) }
    }

    private func toggle(_ rule: Forward, _ on: Bool) {
        update { rules in
            if let index = rules.firstIndex(where: { $0.id == rule.id }) { rules[index].enabled = on }
        }
        Task { if on { await forwards.open(rule) } else { await forwards.close(rule) } }
    }

    private func remove(_ rule: Forward) {
        Task { await forwards.close(rule) }
        update { $0.removeAll { $0.id == rule.id } }
    }

    private func update(_ change: (inout [Forward]) -> Void) {
        guard var current = workspace.library.server(server.id) else { return }
        change(&current.forwards)
        withAnimation(Motion.bubbleY) { workspace.library.save(current) }
    }
}

// MARK: - 状态的记号

/// 一条规则现在怎样。形状各不相同，不靠颜色也分得清。
enum ForwardMark {
    case good, doubtful, failed, busy, off

    init(_ state: ForwardState) {
        switch state {
        case .off: self = .off
        case .starting, .checking: self = .busy
        case .on(let warning): self = warning == nil ? .good : .doubtful
        case .failed: self = .failed
        }
    }

    var symbol: String {
        switch self {
        case .good: "checkmark.circle.fill"
        case .doubtful: "exclamationmark.triangle.fill"
        case .failed: "xmark.octagon.fill"
        case .busy: "ellipsis.circle"
        case .off: "circle.dashed"
        }
    }

    var color: Color {
        switch self {
        case .good: Palette.calm
        case .doubtful: Palette.busy
        case .failed: Palette.strained
        case .busy, .off: Palette.inkFaint
        }
    }

    var title: String {
        switch self {
        case .good: tr("通了")
        case .doubtful: tr("开着，但用不了")
        case .failed: tr("没有转发")
        case .busy: tr("正在确认")
        case .off: tr("关着")
        }
    }
}

extension Forwarder {
    /// 总数，只列有的。标题栏的提示和面板顶上共用。
    var summary: [(mark: ForwardMark, text: String)] {
        [
            (ForwardMark.good, good.count, tr("{0} 条通了", good.count)),
            (.failed, failed.count, tr("{0} 条没转发", failed.count)),
            (.doubtful, doubtful.count, tr("{0} 条用不了", doubtful.count)),
        ].filter { $0.1 > 0 }.map { ($0.0, $0.2) }
    }
}

// MARK: - 一条规则

/// 开关是“想不想开”，左边的记号是“成了没有”。没成时下面写原因和办法。
private struct ForwardRow: View {
    let rule: Forward
    let state: ForwardState
    let toggle: (Bool) -> Void
    let remove: () -> Void
    let retry: () -> Void
    let takeOver: () -> Void
    @State private var isHovering = false

    private var mark: ForwardMark { ForwardMark(state) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: mark.symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(mark.color)
                    .frame(width: 20).nudge(mark, amount: 0.4)
                    .help(mark.title).accessibilityLabel(mark.title).accessibilityIdentifier("forward.status.\(rule.listenPort)")
                VStack(alignment: .leading, spacing: 2) {
                    Text(source).font(Typeface.figure(14, .bold))
                    Text(destination).font(Typeface.body(11.5)).foregroundStyle(Palette.inkSoft).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if isHovering {
                    Button(action: remove) { Image(systemName: "trash").font(.system(size: 11)) }
                        .buttonStyle(.quiet).help(tr("删除")).accessibilityLabel(tr("删除"))
                }
                Toggle("", isOn: Binding(get: { rule.enabled }, set: toggle)).toggleStyle(JellyToggle())
                    .accessibilityLabel(source).accessibilityIdentifier("forward.\(rule.listenPort)")
            }
            trouble.padding(.leading, 30)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.ink.opacity(isHovering ? 0.09 : 0.045)) }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .animation(Motion.settle, value: isHovering)
    }

    @ViewBuilder private var trouble: some View {
        switch state {
        case .failed(let problem):
            Explanation(title: problem.title, advice: problem.advice(for: rule), command: problem.command(for: rule), color: mark.color, port: rule.listenPort) {
                if case .otherServer = problem {
                    Button(tr("改由这里转发"), action: takeOver).buttonStyle(.small).accessibilityIdentifier("forward.takeOver.\(rule.listenPort)")
                } else {
                    Button(tr("重试"), action: retry).buttonStyle(.small).accessibilityIdentifier("forward.retry.\(rule.listenPort)")
                }
            }
        case .on(let warning?):
            Explanation(title: warning.title, advice: warning.advice, command: nil, color: mark.color, port: rule.listenPort) {
                Button(tr("重试"), action: retry).buttonStyle(.small).accessibilityIdentifier("forward.retry.\(rule.listenPort)")
            }
        case .off, .starting, .checking, .on(nil):
            EmptyView()
        }
    }

    private var source: String {
        rule.kind == .remote ? tr("服务器 {0}", rule.listenPort) : tr("本机 {0}", rule.listenPort)
    }

    private var destination: String {
        switch rule.kind {
        case .local: tr("→ 服务器那边的 {0}", rule.destination)
        case .remote: tr("→ 本机这边的 {0}", rule.destination)
        case .dynamic: tr("SOCKS5 代理")
        }
    }
}

/// 结论、依据和办法、可以复制的命令、能按的按钮。
private struct Explanation<Actions: View>: View {
    let title: String
    let advice: String
    let command: String?
    let color: Color
    let port: Int
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Typeface.body(12.5, .semibold)).foregroundStyle(color)
                .accessibilityIdentifier("forward.reason.\(port)")
            Text(advice).font(Typeface.body(11.5)).foregroundStyle(Palette.inkSoft)
            if let command {
                HStack(spacing: 4) {
                    Text(command).font(Typeface.code(11)).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc").font(.system(size: 11))
                    }
                    .buttonStyle(.quiet).help(tr("复制")).accessibilityLabel(tr("复制"))
                }
                .padding(.leading, 10).padding(.vertical, 2)
                .background { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.well) }
            }
            actions.padding(.top, 2).padding(.bottom, 4)
        }
        .fixedSize(horizontal: false, vertical: true)
        .transition(.opacity)
    }
}
