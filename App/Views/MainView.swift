import SwellCore
import SwiftUI

struct MainView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui

    var body: some View {
        HStack(spacing: 0) {
            Sidebar().frame(width: 216)
            pool.padding(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 8))
        }
        .background(Palette.bank)
        .overlay { cards }
        .ignoresSafeArea()
        .tint(Palette.accent)
        .foregroundStyle(Palette.ink)
        .font(Typeface.body())
    }

    private var pool: some View {
        ZStack {
            Palette.shore
            content
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline) }
        .shadow(color: Palette.shadow.opacity(0.07), radius: 10, y: 3)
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
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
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
                .id(question.id)
        } else if let request = workspace.selectedSession?.files.overwrite, let files = workspace.selectedSession?.files {
            CardOverlay(width: 400) { files.resolveOverwrite(.cancel) } content: { OverwriteCard(request: request, files: files) }
        } else if let confirmation = ui.confirmation {
            CardOverlay(width: 400) { ui.confirmation = nil } content: { ConfirmCard(confirmation: confirmation) }
        } else if let server = ui.editing {
            CardOverlay(width: 500) { ui.editing = nil } content: { ServerEditor(server: server) }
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
    @State private var pokes = 0

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
                .nudge(pokes, amount: 0.16, anchor: .bottom)
                .onHover { if $0 { pokes += 1 } }
                .onAppear { pokes += 1 }
                .accessibilityHidden(true)
                .padding(.bottom, 4)
            Text(tr("还没有服务器")).font(Typeface.title(20))
            Text(tr("填上地址和登录方式就能连接，配置会加密保存在这台 Mac 上。")).foregroundStyle(Palette.inkSoft)
                .multilineTextAlignment(.center)
            Button(tr("新建服务器")) { ui.editing = Server() }
                .buttonStyle(.primary).padding(.top, 6).accessibilityIdentifier("empty.new")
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
            Image(systemName: "lock").font(.system(size: 26, weight: .medium)).foregroundStyle(Palette.inkFaint)
            Text(tr("配置还锁着")).font(Typeface.title(20))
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
