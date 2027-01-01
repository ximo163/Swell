import AppKit
import SwellCore
import SwiftUI

struct ServerEditor: View {
    @State var server: Server
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @State private var showsProblems = false
    @FocusState private var addressFocused: Bool

    private var isNew: Bool { workspace.library.server(server.id) == nil }
    private var jumpChoices: [Server] { workspace.library.servers.filter { $0.id != server.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isNew ? tr("新建服务器") : tr("编辑服务器")).font(Typeface.title(22, .heavy)).padding(.bottom, 18)
            VStack(alignment: .leading, spacing: 10) {
                FormRow(label: tr("地址")) {
                    HStack(spacing: 8) {
                        TextField(tr("域名或 IP"), text: $server.address).insetField().focused($addressFocused)
                            .accessibilityIdentifier("address")
                        TextField("22", text: port($server.port)).insetField().frame(width: 72).accessibilityIdentifier("port")
                    }
                }
                FormRow(label: tr("用户名")) {
                    TextField(NSUserName(), text: $server.user).insetField().accessibilityIdentifier("user")
                }
                FormRow(label: tr("名称")) {
                    TextField(server.address.isEmpty ? tr("可以不填") : server.address, text: $server.name).insetField()
                        .accessibilityIdentifier("name")
                }
                FormRow(label: tr("水色")) { colors }

                divider
                FormRow(label: tr("登录方式")) {
                    SegmentedChoice(
                        options: [(.automatic, tr("自动")), (.password, tr("密码")), (.key, tr("密钥文件"))], selection: $server.login.method)
                }
                login

                divider
                FormRow(label: tr("线路")) {
                    SegmentedChoice(
                        options: [(.direct, tr("直连")), (.socks5, "SOCKS5"), (.http, "HTTP"), (.jump, tr("跳板机"))], selection: $server.route.kind)
                }
                route
            }
            .animation(Motion.layout, value: server.login.method)
            .animation(Motion.layout, value: server.route.kind)

            if showsProblems, let problem = server.problems.first {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(Typeface.body(12)).foregroundStyle(Palette.strained)
                    .padding(.top, 14).nudge(problem, amount: 0.08).accessibilityIdentifier("editor.problem")
            }

            HStack(spacing: 10) {
                if !isNew {
                    Button(tr("删除…")) {
                        ui.editing = nil
                        ui.confirmRemoval(of: server, in: workspace)
                    }
                    .buttonStyle(JellyButton(tier: .quiet, isDestructive: true))
                }
                Spacer()
                Button(tr("取消")) { ui.editing = nil }.buttonStyle(.secondary).keyboardShortcut(.cancelAction)
                Button(tr("保存")) { save() }.buttonStyle(.primary).keyboardShortcut(.defaultAction).accessibilityIdentifier("save")
            }
            .padding(.top, 24)
        }
        .padding(26)
        .environment(\.water, server.water)
        .onAppear { addressFocused = true }
    }

    private var divider: some View { Color.clear.frame(height: 6) }

    private var colors: some View {
        HStack(spacing: 11) {
            ForEach(Tint.allCases) { tint in
                let isSelected = server.water == tint
                Button { server.tint = tint } label: {
                    Vessel(
                        size: 36, paint: .init(tint), level: isSelected ? 0.74 : 0.42, isSelected: isSelected, beat: isSelected ? 1 : 0)
                }
                .buttonStyle(VesselButton()).help(tint.title).accessibilityLabel(tint.title)
                .accessibilityAddTraits(isSelected ? .isSelected : []).accessibilityIdentifier("tint.\(tint.rawValue)")
            }
        }
    }

    @ViewBuilder private var login: some View {
        switch server.login.method {
        case .automatic:
            hint(tr("先用这台 Mac 上已有的 SSH 密钥，不行再问密码。"))
        case .password:
            FormRow(label: tr("密码")) {
                SecureField(tr("不填就每次连接时再问"), text: $server.login.password).insetField().accessibilityIdentifier("password")
            }
        case .key:
            FormRow(label: tr("密钥文件")) {
                HStack(spacing: 8) {
                    TextField("~/.ssh/id_ed25519", text: $server.login.keyPath).insetField().accessibilityIdentifier("keyPath")
                    Button(tr("选择…")) { chooseKey() }.buttonStyle(.small)
                }
            }
            FormRow(label: tr("口令")) { SecureField(tr("密钥没加口令就不填"), text: $server.login.passphrase).insetField() }
        }
    }

    @ViewBuilder private var route: some View {
        switch server.route.kind {
        case .direct:
            EmptyView()
        case .socks5, .http:
            FormRow(label: tr("代理地址")) {
                HStack(spacing: 8) {
                    TextField("127.0.0.1", text: $server.route.host).insetField().accessibilityIdentifier("proxyHost")
                    TextField(server.route.kind == .http ? "8080" : "1080", text: port($server.route.port)).insetField().frame(width: 72)
                        .accessibilityIdentifier("proxyPort")
                }
            }
            FormRow(label: tr("代理登录")) {
                HStack(spacing: 8) {
                    TextField(tr("用户名，可不填"), text: $server.route.user).insetField()
                    SecureField(tr("密码"), text: $server.route.password).insetField()
                }
            }
        case .jump:
            if jumpChoices.isEmpty {
                hint(tr("先把跳板机也存成一台服务器，再回来选它。"))
            } else {
                FormRow(label: tr("跳板机")) {
                    Picker("", selection: $server.route.jumpID) {
                        Text(tr("请选择")).tag(UUID?.none)
                        ForEach(jumpChoices) { Text($0.title).tag(UUID?.some($0.id)) }
                    }
                    .labelsHidden().accessibilityIdentifier("jump")
                }
            }
        }
    }

    private func hint(_ text: String) -> some View {
        FormRow(label: "") { Text(text).font(Typeface.body(12)).foregroundStyle(Palette.inkFaint).fixedSize(horizontal: false, vertical: true) }
    }

    private func port(_ value: Binding<Int?>) -> Binding<String> {
        Binding(
            get: { value.wrappedValue.map(String.init) ?? "" },
            set: { value.wrappedValue = Int($0.filter(\.isASCII).filter(\.isNumber).prefix(5)) })
    }

    private func chooseKey() {
        let panel = NSOpenPanel()
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        panel.showsHiddenFiles = true
        panel.message = tr("选择私钥文件，不是 .pub 结尾的那个")
        if panel.runModal() == .OK, let url = panel.url { server.login.keyPath = url.path }
    }

    private func save() {
        server.address = server.address.trimmingCharacters(in: .whitespacesAndNewlines)
        server.user = server.user.trimmingCharacters(in: .whitespacesAndNewlines)
        server.route.host = server.route.host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard server.problems.isEmpty else {
            showsProblems = true
            return
        }
        workspace.library.save(server)
        workspace.selection = server.id
        ui.editing = nil
    }
}
