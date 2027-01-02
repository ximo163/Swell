import SwellCore
import SwiftUI

/// 没连接时看到的：一只大水罐、它是谁、一个“连接”。点了连接，水就涨起来晃个不停。
struct StreamServerPage: View {
    let server: Server
    let session: Session
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @State private var beat = 0

    private var isConnecting: Bool { session.phase == .connecting }
    private var problem: String? { session.problem }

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

            HStack(spacing: 8) { ForEach(server.facts(workspace.library), id: \.text) { Chip(symbol: $0.symbol, text: $0.text) } }.padding(.top, 18)

            if let problem { ProblemNote(text: problem).padding(.top, 18) }

            HStack(spacing: 14) {
                if isConnecting {
                    Button(tr("停止")) { session.disconnect() }
                        .buttonStyle(ThemeButton(size: .large)).keyboardShortcut(.cancelAction)
                } else {
                    Button(problem == nil ? tr("连接") : tr("重新连接")) { session.connect() }
                        .buttonStyle(ThemeButton(tier: .primary, size: .large)).keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("connect")
                    Button(tr("编辑")) { ui.editing = server }.buttonStyle(ThemeButton(size: .large))
                }
            }
            // “连接”一按就换成了“停止”，回弹由这一行接着做完。
            .nudge(isConnecting, amount: -0.15)
            .padding(.top, 26)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: isConnecting) {
            // 连接时不停地晃，平时静着。
            beat += 1
            while isConnecting, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(900))
                beat += 1
            }
        }
    }
}
