import SwellCore
import SwiftUI

struct MainView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui

    @Environment(TerminalPool.self) private var pool

    private var water: Tint { workspace.selectedServer?.water ?? .stream }

    var body: some View {
        HStack(spacing: 0) {
            Rail().frame(width: Rail.width(isWide: workspace.library.isSidebarWide))
            content.frame(maxWidth: .infinity, maxHeight: .infinity).padding([.trailing, .bottom], 12)
        }
        .background { Atmosphere(water: water) }
        .overlay { cards }
        .environment(\.water, water)
        .ignoresSafeArea()
        .tint(water.colors.base)
        .foregroundStyle(Palette.ink)
        .font(Typeface.body())
        .onChange(of: workspace.library.preferences.look, initial: true) { _, look in NSApp.appearance = look.appearance }
        .onChange(of: workspace.library.preferences.blinksCursor, initial: true) { _, blinks in pool.blinksCursor = blinks }
    }

    @ViewBuilder private var content: some View {
        switch workspace.library.state {
        case .loading:
            Color.clear
        case .locked(let reason):
            LockedPage(reason: reason)
        case .ready:
            if let server = workspace.selectedServer, let session = workspace.selectedSession {
                if session.phase == .connected || !session.terminals.isEmpty {
                    SessionView(server: server, session: session).id(server.id)
                } else {
                    ServerPage(server: server, session: session).id(server.id)
                }
            } else {
                EmptyPage()
            }
        }
    }

    @ViewBuilder private var cards: some View {
        if let question = workspace.broker.current {
            CardOverlay(width: 420) { workspace.broker.cancel(question.id) } content: { QuestionCard(question: question) }
                .environment(\.water, question.server.water).id(question.id)
        } else if let request = workspace.selectedSession?.files.overwrite, let files = workspace.selectedSession?.files {
            CardOverlay(width: 400) { files.resolveOverwrite(.cancel) } content: { OverwriteCard(request: request, files: files) }
        } else if let confirmation = ui.confirmation {
            CardOverlay(width: 400) { ui.confirmation = nil } content: { ConfirmCard(confirmation: confirmation) }
        } else if let naming = ui.naming {
            CardOverlay(width: 400) { ui.naming = nil } content: { FolderCard(naming: naming) }
        } else if let server = ui.editing {
            CardOverlay(width: 520) { ui.editing = nil } content: { ServerEditor(server: server) }
                .id(server.id)
        } else if let problem = workspace.library.saveProblem {
            CardOverlay(width: 400) { workspace.library.saveProblem = nil } content: {
                CardBody(title: tr("没有存上"), message: problem) {
                    Button(tr("知道了")) { workspace.library.saveProblem = nil }.buttonStyle(.primary).keyboardShortcut(.defaultAction)
                }
            }
        }
    }
}

/// 一台服务器都没有时。
private struct EmptyPage: View {
    @Environment(UIState.self) private var ui
    @Environment(Workspace.self) private var workspace
    @State private var pokes = 0

    var body: some View {
        VStack(spacing: 14) {
            Button { pokes += 1 } label: {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 156, height: 156)
                    .nudge(pokes, amount: -0.16, anchor: .bottom)
            }
            .buttonStyle(VesselButton()).accessibilityHidden(true)
            .onAppear { pokes += 1 }
            Text(tr("还没有服务器")).font(Typeface.title(32, .heavy))
            Text(tr("填上地址和登录方式就能连接，配置会加密保存在这台 Mac 上。")).foregroundStyle(Palette.inkSoft)
                .multilineTextAlignment(.center)
            Button(tr("新建服务器")) { ui.newServer(in: workspace) }
                .buttonStyle(JellyButton(tier: .primary, size: .large)).padding(.top, 12).accessibilityIdentifier("empty.new")
        }
        .padding(40)
    }
}

/// 配置文件打不开时。旧文件绝不覆盖。
private struct LockedPage: View {
    let reason: String
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill").font(.system(size: 40, weight: .bold)).foregroundStyle(Palette.inkSoft)
            Text(tr("配置还锁着")).font(Typeface.title(28, .heavy))
            Text(reason).foregroundStyle(Palette.inkSoft).multilineTextAlignment(.center).frame(maxWidth: 380)
            HStack(spacing: 10) {
                Button(tr("重新开始")) {
                    ui.confirmation = .init(
                        title: tr("从空配置重新开始？"), message: tr("原来的配置文件会改名留在同一个文件夹里，不会删除。"), action: tr("重新开始")
                    ) { Task { await workspace.library.startOver() } }
                }
                .buttonStyle(.secondary)
                Button(tr("再试一次")) { Task { await workspace.library.load() } }.buttonStyle(.primary)
            }
            .padding(.top, 6)
        }
        .padding(40)
    }
}
