import AppKit
import SwellCore
import SwiftUI

@main
struct SwellApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var ui = UIState()

    private var workspace: Workspace { delegate.workspace }

    var body: some Scene {
        Window("Swell", id: "main") {
            MainView()
                .environment(workspace)
                .environment(ui)
                .environment(delegate.terminals)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1080, height: 700)
        .commands { Menus(workspace: workspace, ui: ui) }

        Settings {
            SettingsView().environment(workspace)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let workspace: Workspace
    let terminals = TerminalPool()

    override init() {
        let environment = ProcessInfo.processInfo.environment
        let folder = environment["SWELL_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/swell")
        let vault = Vault(url: folder.appendingPathComponent("config.vault"), keys: KeychainKeyStore(service: "io.github.ximo163.swell"))
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/swell-helper").path
        workspace = Workspace(storage: ConfigStorage(vault: vault), helperPath: helper)
        super.init()
        let library = workspace.library
        terminals.rightClickCopies = { library.preferences.rightClickCopies }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            await workspace.library.load()
            workspace.selection = workspace.library.servers.first?.id
        }
    }

    // 关掉窗口后连接和端口转发继续工作，点程序坞图标可以再打开。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDidChangeOcclusionState(_ notification: Notification) {
        workspace.setVisible(NSApp.occlusionState.contains(.visible))
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard workspace.sessions.values.contains(where: { !$0.files.transfers.active.isEmpty }) else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = tr("还有文件没传完，确定要退出吗？")
        alert.informativeText = tr("没传完的会记下来，下次连上后可以接着传。")
        alert.addButton(withTitle: tr("继续传输"))
        alert.addButton(withTitle: tr("退出"))
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) { workspace.shutDown() }
}

struct Menus: Commands {
    let workspace: Workspace
    let ui: UIState

    private var session: Session? {
        guard let session = workspace.selectedSession, session.phase == .connected else { return nil }
        return session
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(tr("新建服务器")) { ui.newServer(in: workspace) }
                .keyboardShortcut("n").disabled(workspace.library.state != .ready)
            Button(tr("新建文件夹…")) { ui.naming = .init() }
                .keyboardShortcut("n", modifiers: [.command, .shift]).disabled(workspace.library.state != .ready)
            Button(tr("新终端")) { session?.newTerminal() }
                .keyboardShortcut("t").disabled(session == nil)
        }
        CommandGroup(replacing: .saveItem) {
            Button(tr("关闭终端")) {
                if let session, let id = session.activeTerminal { session.closeTerminal(id) } else { NSApp.keyWindow?.performClose(nil) }
            }
            .keyboardShortcut("w")
        }
        CommandGroup(after: .textEditing) {
            Button(tr("在终端里查找…")) {
                let item = NSMenuItem()
                item.tag = NSTextFinder.Action.showFindInterface.rawValue
                NSApp.sendAction(#selector(NSResponder.performTextFinderAction(_:)), to: nil, from: item)
            }
            .keyboardShortcut("f").disabled(session == nil)
        }
        CommandGroup(before: .toolbar) {
            Button(tr("文件")) { ui.toggle(.files) }.keyboardShortcut("e", modifiers: [.command, .shift]).disabled(session == nil)
            Button(tr("端口转发")) { ui.toggle(.forwards) }.keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(session == nil)
            Button(tr("健康状态")) { ui.toggle(.health) }.keyboardShortcut("i", modifiers: [.command, .shift]).disabled(session == nil)
            Divider()
            Menu(tr("主题")) {
                ForEach(Themes.all, id: \.id) { theme in
                    Toggle(theme.title, isOn: Binding(get: { Themes.current.id == theme.id }, set: { _ in Reveal.use(theme.id, in: workspace.library) }))
                }
            }
            .disabled(workspace.library.state != .ready)
            Divider()
            Button(tr("放大文字")) { workspace.library.setFontSize(workspace.library.fontSize + 1) }.keyboardShortcut("+")
            Button(tr("缩小文字")) { workspace.library.setFontSize(workspace.library.fontSize - 1) }.keyboardShortcut("-")
            Button(tr("默认大小")) { workspace.library.setFontSize(13) }.keyboardShortcut("0")
            Divider()
        }
    }
}
