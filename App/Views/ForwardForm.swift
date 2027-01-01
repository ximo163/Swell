import SwellCore
import SwiftUI

/// 正在填的转发规则。面板收起、换服务器时都留着，填到一半不会丢。
struct ForwardDraft: Equatable {
    /// 在改哪一条；nil 是新加。
    var id: UUID?
    var enabled = true
    var kind = Forward.Kind.local
    var listen = ""
    var host = "127.0.0.1"
    var target = ""
    var note = ""

    init() {}

    init(_ rule: Forward) {
        id = rule.id
        enabled = rule.enabled
        kind = rule.kind
        listen = String(rule.listenPort)
        host = rule.targetHost
        target = rule.targetPort > 0 ? String(rule.targetPort) : ""
        note = rule.note ?? ""
    }

    /// 一个字都还没填。
    var isBlank: Bool { id == nil && listen.isEmpty && target.isEmpty && note.isEmpty }

    var rule: Forward {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return Forward(
            id: id ?? UUID(), kind: kind, listenPort: Int(listen.trimmingCharacters(in: .whitespaces)) ?? 0,
            targetHost: host.trimmingCharacters(in: .whitespaces), targetPort: Int(target.trimmingCharacters(in: .whitespaces)) ?? 0,
            enabled: enabled, note: note.isEmpty ? nil : note)
    }

    /// 放进规则列表：改的替换原来那条，新的加到最后。
    func put(into rules: inout [Forward]) {
        let rule = rule
        if let index = rules.firstIndex(where: { $0.id == rule.id }) { rules[index] = rule } else { rules.append(rule) }
    }
}

/// 填一条转发规则。端口转发面板和服务器的编辑卡片共用。
struct ForwardForm: View {
    @Binding var draft: ForwardDraft
    /// 新加时按钮上的字；改的时候是“保存修改”。
    let addTitle: String
    let submit: () -> Void
    /// 不改了。新加时为 nil 就不显示“取消”。
    var cancel: (() -> Void)?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SegmentedChoice(
                options: [(.local, tr("本机")), (.remote, tr("服务器")), (.dynamic, tr("SOCKS 代理"))], selection: $draft.kind)
            Text(explanation).font(Typeface.body(11.5)).foregroundStyle(Palette.inkSoft).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                TextField(tr("端口"), text: $draft.listen).insetField().frame(width: 68).accessibilityIdentifier("forward.listen")
                if draft.kind != .dynamic {
                    Image(systemName: "arrow.right").foregroundStyle(Palette.inkFaint)
                    TextField(tr("目标地址"), text: $draft.host).insetField().accessibilityIdentifier("forward.host")
                    TextField(tr("端口"), text: $draft.target).insetField().frame(width: 68).accessibilityIdentifier("forward.target")
                } else {
                    Spacer()
                }
            }
            .animation(Motion.layout, value: draft.kind)
            TextField(tr("备注，可不填"), text: $draft.note).insetField().accessibilityIdentifier("forward.note")
            HStack {
                if let problem { Text(problem).font(Typeface.body(11.5)).foregroundStyle(Palette.strained) }
                Spacer()
                if draft.id != nil, let cancel { Button(tr("取消"), action: cancel).buttonStyle(.secondary) }
                Button(draft.id == nil ? addTitle : tr("保存修改")) {
                    problem = draft.rule.problems.first
                    if problem == nil { submit() }
                }
                .buttonStyle(.primary).accessibilityIdentifier("forward.add")
            }
        }
        .onChange(of: draft) { problem = nil }
    }

    private var explanation: String {
        switch draft.kind {
        case .local: tr("访问本机的端口，就等于从服务器上访问目标地址。")
        case .remote: tr("访问服务器的端口，就等于从本机访问目标地址。")
        case .dynamic: tr("在本机开一个 SOCKS5 代理，流量从服务器出去。")
        }
    }
}

/// 一条规则写成两行：端口和备注，目标。
struct ForwardTitle: View {
    let rule: Forward

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(rule.source).font(Typeface.figure(14, .bold)).fixedSize()
                if let note = rule.note {
                    Text(note).font(Typeface.body(12.5, .medium)).foregroundStyle(Palette.inkSoft).lineLimit(1).truncationMode(.tail)
                        .help(note).accessibilityIdentifier("forward.note.\(rule.listenPort)")
                }
            }
            Text(rule.summary).font(Typeface.body(11.5)).foregroundStyle(Palette.inkSoft).lineLimit(1).truncationMode(.middle)
        }
    }
}

extension Forward {
    var source: String { kind == .remote ? tr("服务器 {0}", listenPort) : tr("本机 {0}", listenPort) }

    var summary: String {
        switch kind {
        case .local: tr("→ 服务器那边的 {0}", destination)
        case .remote: tr("→ 本机这边的 {0}", destination)
        case .dynamic: tr("SOCKS5 代理")
        }
    }
}
