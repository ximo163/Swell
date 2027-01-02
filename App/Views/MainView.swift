import SwellCore
import SwiftUI

/// 主窗口。里面怎么摆全由主题决定，这里只管换主题、换深浅，以及盖在最上面的卡片。
struct MainView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @Environment(TerminalPool.self) private var pool

    private var water: Tint { workspace.selectedServer?.water ?? .stream }
    private var options: Preferences { workspace.library.preferences }

    var body: some View {
        let theme = Themes.current
        theme.shell()
            .id(theme.id)
            .overlay { cards }
            .environment(\.water, water)
            .ignoresSafeArea()
            .background { Palette.canvas.ignoresSafeArea() }
            .background { RevealAnchor() }
            .tint(water.colors.base)
            .foregroundStyle(Palette.ink)
            .font(Typeface.body())
            .frame(minWidth: theme.minWidth(workspace.library), minHeight: 480)
            // 搜索框不能一直占着键盘：选了一台，键盘就该交出来，连上后给终端。
            .onChange(of: workspace.selection) { Reveal.window?.makeFirstResponder(nil) }
            .onChange(of: options.theme, initial: true) { _, id in Themes.shared.use(id) }
            .onChange(of: options.animates, initial: true) { _, animates in Themes.shared.animates = animates }
            .followsMotionSetting()
            .onChange(of: options.look, initial: true) { old, look in
                if old != look, theme.moves.revealsLook {
                    Reveal.run { NSApp.appearance = look.appearance }
                } else {
                    NSApp.appearance = look.appearance
                }
            }
            .onChange(of: options.blinksCursor, initial: true) { _, blinks in pool.blinksCursor = blinks }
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

/// 侧栏旁边那一大块现在该放什么：选中的服务器、一台都没有、或者配置打不开。
struct StageSwitch<Page: View, Empty: View>: View {
    @ViewBuilder let page: (Server, Session) -> Page
    @ViewBuilder let empty: () -> Empty
    @Environment(Workspace.self) private var workspace

    var body: some View {
        switch workspace.library.state {
        case .loading:
            Color.clear
        case .locked(let reason):
            LockedPage(reason: reason)
        case .ready:
            if let server = workspace.selectedServer, let session = workspace.selectedSession {
                page(server, session)
            } else {
                empty()
            }
        }
    }
}

/// 一台服务器都没有时。`style` 是点图标的手感。
struct EmptyPage<Style: ButtonStyle>: View {
    let style: Style
    var iconSize: CGFloat = 156
    @Environment(UIState.self) private var ui
    @Environment(Workspace.self) private var workspace
    @State private var pokes = 0

    var body: some View {
        VStack(spacing: 14) {
            Button { pokes += 1 } label: {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: iconSize, height: iconSize)
                    .nudge(pokes, amount: -0.16, anchor: .bottom)
            }
            .buttonStyle(style).accessibilityHidden(true)
            .onAppear { pokes += 1 }
            Text(tr("还没有服务器")).font(Typeface.title(32, .heavy))
            Text(tr("填上地址和登录方式就能连接，配置会加密保存在这台 Mac 上。")).foregroundStyle(Palette.inkSoft)
                .multilineTextAlignment(.center)
            Button(tr("新建服务器")) { ui.newServer(in: workspace) }
                .buttonStyle(ThemeButton(tier: .primary, size: .large)).padding(.top, 12).accessibilityIdentifier("empty.new")
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
