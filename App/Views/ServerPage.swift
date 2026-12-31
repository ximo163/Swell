import SwellCore
import SwiftUI

/// 没连接时看到的：这是哪台、怎么走、一个“连接”。
struct ServerPage: View {
    let server: Server
    let session: Session
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Text(server.title).font(Typeface.title(30)).lineLimit(1)
                if session.phase == .connecting { Ripples(color: Palette.accent).frame(width: 44, height: 44) }
            }
            .frame(height: 44)
            Text(server.subtitle).font(Typeface.code(13)).foregroundStyle(Palette.inkSoft).textSelection(.enabled)

            VStack(alignment: .leading, spacing: 7) {
                ForEach(facts, id: \.text) { fact in
                    Label { Text(fact.text) } icon: { Image(systemName: fact.symbol).foregroundStyle(Palette.inkFaint).frame(width: 18) }
                }
            }
            .font(Typeface.body(12)).foregroundStyle(Palette.inkSoft).padding(.top, 20)

            if let problem {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.strained)
                    Text(problem).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .font(Typeface.body(12.5))
                .padding(12)
                .background { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.strained.opacity(0.09)) }
                .nudge(problem, amount: 0.05)
                .padding(.top, 20)
                .accessibilityIdentifier("problem")
            }

            HStack(spacing: 10) {
                if session.phase == .connecting {
                    Button(tr("停止")) { session.disconnect() }.buttonStyle(.secondary).keyboardShortcut(.cancelAction)
                    Text(tr("正在连接…")).foregroundStyle(Palette.inkSoft)
                } else {
                    Button(problem == nil ? tr("连接") : tr("重新连接")) { session.connect() }
                        .buttonStyle(.primary).keyboardShortcut(.defaultAction).accessibilityIdentifier("connect")
                    Button(tr("编辑")) { ui.editing = server }.buttonStyle(.secondary)
                }
            }
            .frame(height: 36)
            // “连接”一按就换成了“停止”，回弹由这一行接着做完。
            .nudge(session.phase == .connecting, amount: 0.13, anchor: .leading)
            .padding(.top, 26)
        }
        .frame(maxWidth: 460, alignment: .leading)
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var problem: String? {
        switch session.phase {
        case .failed(let text), .lost(let text): text
        case .idle, .connecting, .connected: nil
        }
    }

    private var facts: [(symbol: String, text: String)] {
        var facts: [(String, String)] = []
        switch server.login.method {
        case .automatic: facts.append(("key", tr("用这台 Mac 上的 SSH 密钥登录，不行再问密码")))
        case .password: facts.append(("ellipsis.rectangle", server.login.password.isEmpty ? tr("用密码登录，连接时再问") : tr("用保存的密码登录")))
        case .key: facts.append(("key", tr("用密钥 {0} 登录", (server.login.keyPath as NSString).lastPathComponent)))
        }
        switch server.route.kind {
        case .direct: break
        case .socks5: facts.append(("arrow.triangle.turn.up.right.diamond", tr("经 SOCKS5 代理 {0}", proxyAddress)))
        case .http: facts.append(("arrow.triangle.turn.up.right.diamond", tr("经 HTTP 代理 {0}", proxyAddress)))
        case .jump:
            let name = workspace.library.server(server.route.jumpID)?.title ?? tr("（已删除）")
            facts.append(("arrow.triangle.turn.up.right.diamond", tr("经跳板机 {0}", name)))
        }
        let count = server.forwards.filter(\.enabled).count
        if count > 0 { facts.append(("arrow.left.arrow.right", tr("连接后打开 {0} 条端口转发", count))) }
        return facts
    }

    private var proxyAddress: String { "\(server.route.host):\(server.route.port ?? 0)" }
}
