import SwellCore
import SwiftUI

/// 没连接时看到的：一只大水罐、它是谁、一个“连接”。点了连接，水就涨起来晃个不停。
struct ServerPage: View {
    let server: Server
    let session: Session
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @State private var beat = 0

    private var isConnecting: Bool { session.phase == .connecting }

    var body: some View {
        VStack(spacing: 0) {
            Button { beat += 1 } label: {
                Vessel(
                    size: 148, paint: .init(server.water), level: isConnecting ? 0.58 : 0.2, letter: server.initial, beat: beat,
                    strength: isConnecting ? 1.5 : 0.7)
            }
            .buttonStyle(VesselButton()).accessibilityHidden(true)

            Text(server.title).font(Typeface.title(38, .heavy)).lineLimit(1).minimumScaleFactor(0.5).padding(.top, 20)
            Text(server.subtitle).font(Typeface.code(14)).foregroundStyle(Palette.inkSoft).textSelection(.enabled).padding(.top, 3)

            HStack(spacing: 8) { ForEach(facts, id: \.text) { Chip(symbol: $0.symbol, text: $0.text) } }.padding(.top, 18)

            if let problem {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.strained)
                    Text(problem).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .font(Typeface.body(12.5, .medium))
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.card) }
                .frame(maxWidth: 480)
                .nudge(problem, amount: 0.07)
                .padding(.top, 18)
                .accessibilityIdentifier("problem")
            }

            HStack(spacing: 14) {
                if isConnecting {
                    Button(tr("停止")) { session.disconnect() }
                        .buttonStyle(JellyButton(size: .large)).keyboardShortcut(.cancelAction)
                } else {
                    Button(problem == nil ? tr("连接") : tr("重新连接")) { session.connect() }
                        .buttonStyle(JellyButton(tier: .primary, size: .large)).keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("connect")
                    Button(tr("编辑")) { ui.editing = server }.buttonStyle(JellyButton(size: .large))
                }
            }
            // “连接”一按就换成了“停止”，回弹由这一行接着做完。
            .nudge(isConnecting, amount: -0.15)
            .padding(.top, 26)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: isConnecting) {
            // 连接时不停地晃；平时隔几秒动一下，像有风吹过。
            while !Task.isCancelled {
                beat += 1
                try? await Task.sleep(for: isConnecting ? .milliseconds(900) : .seconds(5))
            }
        }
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
        case .automatic: facts.append(("key.fill", tr("用这台 Mac 上的 SSH 密钥登录，不行再问密码")))
        case .password:
            facts.append(("ellipsis.rectangle.fill", server.login.password.isEmpty ? tr("用密码登录，连接时再问") : tr("用保存的密码登录")))
        case .key: facts.append(("key.fill", tr("用密钥 {0} 登录", (server.login.keyPath as NSString).lastPathComponent)))
        }
        let route = "arrow.triangle.turn.up.right.diamond.fill"
        switch server.route.kind {
        case .direct: break
        case .socks5: facts.append((route, tr("经 SOCKS5 代理 {0}", proxyAddress)))
        case .http: facts.append((route, tr("经 HTTP 代理 {0}", proxyAddress)))
        case .jump: facts.append((route, tr("经跳板机 {0}", workspace.library.server(server.route.jumpID)?.title ?? tr("（已删除）"))))
        }
        let count = server.forwards.filter(\.enabled).count
        if count > 0 { facts.append(("arrow.left.arrow.right", tr("连接后打开 {0} 条端口转发", count))) }
        return facts
    }

    private var proxyAddress: String { "\(server.route.host):\(server.route.port ?? 0)" }
}
