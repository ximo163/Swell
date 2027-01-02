import AppKit
import SwellCore
import SwiftUI

struct ForwardsPanel: View {
    let server: Server
    let session: Session
    @Environment(Workspace.self) private var workspace

    @Environment(UIState.self) private var ui

    private var forwards: Forwarder { session.forwards }
    private var isEditing: Bool { ui.forwardDrafts[server.id] != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHeader(title: tr("端口转发")) {
                if !server.forwards.isEmpty {
                    Button {
                        withAnimation(Motion.layout) { ui.forwardDrafts[server.id] = isEditing ? nil : ForwardDraft() }
                    } label: {
                        Image(systemName: "plus").font(.system(size: 11, weight: .heavy))
                    }
                    .buttonStyle(.toggle(isEditing, size: .small)).help(tr("添加规则")).accessibilityLabel(tr("添加规则"))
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
            if isEditing || server.forwards.isEmpty { editor.transition(.opacity) }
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
                    rule: rule, state: forwards.state(rule.id), toggle: { toggle(rule, $0) },
                    edit: { withAnimation(Motion.layout) { ui.forwardDrafts[server.id] = ForwardDraft(rule) } },
                    remove: {
                        if ui.forwardDrafts[server.id]?.id == rule.id { close() }
                        update { $0.removeAll { $0.id == rule.id } }
                    },
                    retry: { Task { await forwards.retry(rule) } }, takeOver: { Task { await forwards.takeOver(rule) } }
                )
                .transition(.scale(scale: 0.9, anchor: .top).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .animation(Motion.layout, value: server.forwards.map { forwards.state($0.id) })
    }

    // MARK: 添加和修改

    private var draft: Binding<ForwardDraft> {
        Binding(get: { ui.forwardDrafts[server.id] ?? ForwardDraft() }, set: { value in
            // 表单收起时，正在输入的框会再写一次值；那时已经不在编辑了，写进去会把表单又打开。
            // 规则要现查：手上的 `server` 可能还是加之前的那份。
            guard isEditing || workspace.library.server(server.id)?.forwards.isEmpty == true else { return }
            ui.forwardDrafts[server.id] = value
        })
    }

    private func close() { withAnimation(Motion.layout) { ui.forwardDrafts[server.id] = nil } }

    private var editor: some View {
        ForwardForm(draft: draft, addTitle: tr("添加并打开")) {
            let filled = draft.wrappedValue
            update { filled.put(into: &$0) }
            close()
        } cancel: {
            close()
        }
        // 换一条改时，里面的提示也要重来。
        .id(draft.wrappedValue.id)
        .padding(16)
        .background { Palette.well }
    }

    /// 改规则，存下来，再让正在跑的转发跟上。
    private func update(_ change: (inout [Forward]) -> Void) {
        guard var current = workspace.library.server(server.id) else { return }
        let old = current.forwards
        change(&current.forwards)
        withAnimation(Motion.bubbleY) { workspace.library.save(current) }
        Task { await forwards.apply(replacing: old) }
    }

    private func toggle(_ rule: Forward, _ on: Bool) {
        update { rules in
            if let index = rules.firstIndex(where: { $0.id == rule.id }) { rules[index].enabled = on }
        }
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
    let edit: () -> Void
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
                ForwardTitle(rule: rule)
                Spacer(minLength: 4)
                if isHovering {
                    Button(action: edit) { Image(systemName: "pencil").font(.system(size: 11, weight: .bold)) }
                        .buttonStyle(.quiet).help(tr("修改")).accessibilityLabel(tr("修改")).accessibilityIdentifier("forward.edit.\(rule.listenPort)")
                    Button(action: remove) { Image(systemName: "trash").font(.system(size: 11)) }
                        .buttonStyle(.quiet).help(tr("删除")).accessibilityLabel(tr("删除"))
                }
                Toggle("", isOn: Binding(get: { rule.enabled }, set: toggle)).toggleStyle(ThemeToggle())
                    .accessibilityLabel(rule.source).accessibilityIdentifier("forward.\(rule.listenPort)")
            }
            trouble.padding(.leading, 30)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background { RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(Palette.ink.opacity(isHovering ? 0.09 : 0.045)) }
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
                .background { RoundedRectangle(cornerRadius: Radius.tile, style: .continuous).fill(Palette.well) }
            }
            actions.padding(.top, 2).padding(.bottom, 4)
        }
        .fixedSize(horizontal: false, vertical: true)
        .transition(.opacity)
    }
}
