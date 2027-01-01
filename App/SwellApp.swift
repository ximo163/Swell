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
                .frame(minWidth: 760, minHeight: 480)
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
        alert.informativeText = tr("退出后没传完的文件要重新传。")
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
            Button(tr("放大文字")) { workspace.library.setFontSize(workspace.library.fontSize + 1) }.keyboardShortcut("+")
            Button(tr("缩小文字")) { workspace.library.setFontSize(workspace.library.fontSize - 1) }.keyboardShortcut("-")
            Button(tr("默认大小")) { workspace.library.setFontSize(13) }.keyboardShortcut("0")
            Divider()
        }
    }
}

struct SettingsView: View {
    @Environment(Workspace.self) private var workspace
    @State private var choice = SettingsView.storedLanguage

    private static let key = "AppleLanguages"

    /// 用户为这个 App 单独选过的语言；没选过时为 nil，跟随系统。
    private static var storedLanguage: Language? {
        let own = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }
        return (own?[key] as? [String]).map(Language.preferred)
    }

    var body: some View {
        Form {
            Picker(tr("语言"), selection: $choice) {
                Text(tr("跟随系统")).tag(Language?.none)
                ForEach(Language.allCases) { Text($0.ownName).tag(Language?.some($0)) }
            }
            .accessibilityIdentifier("language")
            Stepper(
                tr("终端字号：{0}", Int(workspace.library.fontSize)),
                value: Binding(get: { workspace.library.fontSize }, set: { workspace.library.setFontSize($0) }), in: 9...28)
            Picker(
                tr("终端底色"),
                selection: Binding(get: { workspace.library.terminalFollowsSystem }, set: { workspace.library.setTerminalFollowsSystem($0) })
            ) {
                Text(tr("始终深色")).tag(false)
                Text(tr("跟随系统")).tag(true)
            }
            .accessibilityIdentifier("terminalLook")
            LabeledContent(tr("配置")) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("~/.config/swell/config.vault").font(Typeface.code()).textSelection(.enabled)
                    Text(tr("已加密。密钥在这台 Mac 的登录钥匙串里，拷到别的电脑打不开。"))
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: choice) {
            if let choice {
                UserDefaults.standard.set([choice.rawValue], forKey: Self.key)
                Localization.shared.language = choice
            } else {
                UserDefaults.standard.removeObject(forKey: Self.key)
                Localization.shared.language = Language.preferred(Locale.preferredLanguages)
            }
        }
    }
}
