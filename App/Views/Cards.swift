import SwellCore
import SwiftUI

/// 卡片的骨架：标题、说明、中间内容、右下角按钮。
struct CardBody<Middle: View, Actions: View>: View {
    let title: String
    let message: String
    @ViewBuilder var middle: Middle
    @ViewBuilder var actions: Actions

    init(title: String, message: String, @ViewBuilder middle: () -> Middle, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.message = message
        self.middle = middle()
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(Typeface.title(21, .heavy)).fixedSize(horizontal: false, vertical: true)
            Text(message).foregroundStyle(Palette.inkSoft).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            middle.padding(.top, 14)
            HStack(spacing: 10) {
                Spacer()
                actions
            }
            .padding(.top, 20)
        }
        .padding(26)
    }
}

extension CardBody where Middle == EmptyView {
    init(title: String, message: String, @ViewBuilder actions: () -> Actions) {
        self.init(title: title, message: message, middle: { EmptyView() }, actions: actions)
    }
}

struct ConfirmCard: View {
    let confirmation: UIState.Confirmation
    @Environment(UIState.self) private var ui

    var body: some View {
        CardBody(title: confirmation.title, message: confirmation.message) {
            Button(tr("取消")) { ui.confirmation = nil }.buttonStyle(.secondary).keyboardShortcut(.cancelAction)
            Button(confirmation.action) {
                ui.confirmation = nil
                confirmation.perform()
            }
            .buttonStyle(.destructive).accessibilityIdentifier("confirm")
        }
    }
}

/// 给文件夹起名字：新建或者改名。
struct FolderCard: View {
    let naming: UIState.FolderNaming
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @State private var name = ""
    @FocusState private var isFocused: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        CardBody(title: naming.id == nil ? tr("新建文件夹") : tr("文件夹改名"), message: tr("把服务器按项目、环境分开放。可以一层套一层。")) {
            TextField(tr("名字"), text: $name).insetField().focused($isFocused).onSubmit(save).accessibilityIdentifier("folder.name")
                .onAppear {
                    name = naming.name
                    isFocused = true
                }
        } actions: {
            Button(tr("取消")) { ui.naming = nil }.buttonStyle(.secondary).keyboardShortcut(.cancelAction)
            Button(tr("好")) { save() }.buttonStyle(.primary).keyboardShortcut(.defaultAction).disabled(trimmed.isEmpty)
                .accessibilityIdentifier("folder.save")
        }
    }

    private func save() {
        guard !trimmed.isEmpty, ui.naming != nil else { return }
        ui.naming = nil
        withAnimation(Motion.bubbleY) {
            if var folder = workspace.library.folder(naming.id) {
                folder.name = trimmed
                workspace.library.save(folder)
            } else {
                let folder = SwellCore.Folder(name: trimmed, parentID: naming.parentID)
                workspace.library.save(folder)
                if let server = naming.server { workspace.library.move(server, into: folder.id) }
            }
        }
    }
}

struct OverwriteCard: View {
    let request: OverwriteRequest
    let files: FileBrowser

    var body: some View {
        CardBody(
            title: request.names.count == 1
                ? tr("「{0}」已经在服务器上了", request.names[0]) : tr("有 {0} 个同名文件已经在服务器上了", request.names.count),
            message: tr("替换后，服务器上原来的内容不能恢复。")
        ) {
            Button(tr("取消")) { files.resolveOverwrite(.cancel) }.buttonStyle(.secondary).keyboardShortcut(.cancelAction)
            Button(tr("替换")) { files.resolveOverwrite(.replace) }.buttonStyle(ThemeButton(isDestructive: true))
                .accessibilityIdentifier("replace")
            Button(tr("两个都留")) { files.resolveOverwrite(.keepBoth) }.buttonStyle(.primary).keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("keepBoth")
        }
    }
}

/// ssh 问的问题：指纹、密码、验证码。
struct QuestionCard: View {
    let question: Question
    @Environment(Workspace.self) private var workspace
    @State private var text = ""
    @State private var remember = false
    @FocusState private var isFocused: Bool

    private var name: String { question.server.title }

    var body: some View {
        switch question.kind {
        case .hostKey(let algorithm, let fingerprint):
            CardBody(title: tr("第一次连接「{0}」", name), message: tr("请和服务器管理员给的指纹核对。信任之后，指纹变了会提醒你。")) {
                VStack(alignment: .leading, spacing: 4) {
                    if !algorithm.isEmpty { Text(algorithm).font(Typeface.title(11, .medium)).foregroundStyle(Palette.inkFaint) }
                    Text(fingerprint).font(Typeface.code(12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background { RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(Palette.well) }
            } actions: {
                Button(tr("不连了")) { workspace.broker.cancel(question.id) }.buttonStyle(.secondary).keyboardShortcut(.cancelAction)
                Button(tr("信任并连接")) { send() }.buttonStyle(.primary).keyboardShortcut(.defaultAction).accessibilityIdentifier("trust")
            }
        case .password(let wasWrong):
            secret(title: tr("「{0}」的密码", name), message: wasWrong ? tr("刚才的密码没有通过，请再输一次。") : question.server.subtitle, canRemember: true)
        case .passphrase(let wasWrong):
            secret(
                title: tr("密钥的口令"),
                message: wasWrong ? tr("刚才的口令不对，请再输一次。") : tr("密钥 {0} 加了口令。", question.server.login.keyPath), canRemember: true)
        case .code(let prompt):
            secret(title: tr("「{0}」要求验证", name), message: prompt, canRemember: false)
        }
    }

    private func secret(title: String, message: String, canRemember: Bool) -> some View {
        CardBody(title: title, message: message) {
            VStack(alignment: .leading, spacing: 10) {
                SecureField("", text: $text).insetField().onSubmit(send).focused($isFocused).accessibilityIdentifier("secret")
                if canRemember {
                    HStack(spacing: 8) {
                        Toggle("", isOn: $remember).toggleStyle(ThemeToggle())
                        Text(tr("记住，下次不用再输")).font(Typeface.body(12)).foregroundStyle(Palette.inkSoft)
                    }
                }
            }
            .onAppear { isFocused = true }
        } actions: {
            Button(tr("取消")) { workspace.broker.cancel(question.id) }.buttonStyle(.secondary).keyboardShortcut(.cancelAction)
            Button(tr("继续")) { send() }.buttonStyle(.primary).keyboardShortcut(.defaultAction).disabled(text.isEmpty)
        }
    }

    private func send() { workspace.broker.answer(question.id, Answer(text: text, remember: remember)) }
}
