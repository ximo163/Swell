import AppKit
import SwellCore
import SwiftUI

struct FilesPanel: View {
    let files: FileBrowser
    @Environment(UIState.self) private var ui
    @State private var selection: Set<String> = []
    @State private var naming: Naming?
    @State private var name = ""
    @FocusState private var nameFocused: Bool
    @Environment(\.water) private var water

    private enum Naming: Equatable { case folder, rename(RemoteEntry) }

    private var downloads: URL { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0] }
    /// 点了文件夹马上写上它的名字，不等内容回来。
    private var heading: String { files.destination ?? files.path }
    private var selected: [RemoteEntry] { files.entries.filter { selection.contains($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            header
            if naming != nil { nameField }
            if let problem = files.problem { problemRow(problem) }
            list
            actions
            TransferList(queue: files.transfers)
        }
        .animation(Motion.bubbleY, value: naming)
        .task { await files.openIfNeeded() }
        .onChange(of: files.path) { selection = [] }
    }

    // MARK: 顶部

    private var header: some View {
        VStack(spacing: 10) {
            PanelHeader(title: heading.isEmpty ? tr("文件") : RemotePath.name(heading)) {
                if files.isLoading { ProgressView().controlSize(.small).padding(.trailing, 6) }
                Button { Task { await files.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.quiet).help(tr("刷新")).accessibilityLabel(tr("刷新"))
                Menu {
                    Button(tr("新建文件夹")) { begin(.folder, "") }.disabled(files.destination != nil)
                    Toggle(tr("显示隐藏文件"), isOn: Binding(get: { files.showsHidden }, set: { files.showsHidden = $0 }))
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 28).accessibilityLabel(tr("更多"))
                .accessibilityIdentifier("files.more")
            }
            HStack(spacing: 6) {
                Button { Task { await files.goUp() } } label: { Image(systemName: "chevron.up").font(.system(size: 11, weight: .bold)) }
                    .buttonStyle(.quiet).disabled(files.path == "/" || files.path.isEmpty).help(tr("上一级"))
                    .accessibilityLabel(tr("上一级")).accessibilityIdentifier("files.up")
                PathField(path: heading) { target in Task { await files.open(target) } }
            }
            .padding(.leading, 12).padding(.trailing, 18).padding(.bottom, 8)
        }
    }

    private func problemRow(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(Typeface.body(12)).foregroundStyle(Palette.strained).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button { files.problem = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.quiet).accessibilityLabel(tr("关闭"))
        }
        .padding(.leading, 18).padding(.trailing, 10)
    }

    private var nameField: some View {
        HStack(spacing: 8) {
            TextField(tr("名字"), text: $name).insetField().focused($nameFocused).onSubmit(finishNaming)
                .accessibilityIdentifier("files.name")
            Button(tr("取消")) { naming = nil }.buttonStyle(.small)
            Button(tr("好")) { finishNaming() }.buttonStyle(.small).disabled(name.isEmpty)
        }
        .padding(.horizontal, 14).padding(.bottom, 8)
        .onAppear { nameFocused = true }
        .transition(.opacity)
    }

    private func begin(_ what: Naming, _ initial: String) {
        name = initial
        naming = what
    }

    private func finishNaming() {
        guard let naming, !name.isEmpty else { return }
        let name = name
        self.naming = nil
        Task {
            switch naming {
            case .folder: await files.makeFolder(name)
            case .rename(let entry): await files.rename(entry, to: name)
            }
        }
    }

    // MARK: 列表

    private var list: some View {
        FileTable(
            entries: files.entries, language: Localization.shared.language, water: water, theme: Themes.current.id, selection: $selection, open: open, download: { files.download($0, to: downloads) },
            fulfil: { try await files.download($0, exactlyTo: $1) }, peek: { files.prefetch($0) }, menu: menu
        )
        .opacity(files.destination == nil ? 1 : 0.3)
        .allowsHitTesting(files.destination == nil)
        .animation(Motion.settle, value: files.destination == nil)
        .overlay {
            if files.destination != nil {
                ProgressView().controlSize(.regular)
            } else if files.entries.isEmpty, !files.isLoading, !files.path.isEmpty {
                Text(tr("空文件夹，把文件拖进来就能上传")).font(Typeface.body(12)).foregroundStyle(Palette.inkFaint)
                    .allowsHitTesting(false)
            }
        }
    }

    /// 双击文件夹是进入，双击文件是下载。
    private func open(_ chosen: [RemoteEntry]) {
        // 刚列出来的链接可能还没查清指向什么，先当文件夹试。
        if chosen.count == 1, chosen[0].isDirectory || chosen[0].attributes.isSymlink && files.isLoading {
            Task { await files.open(chosen[0]) }
        } else {
            files.download(chosen, to: downloads)
        }
    }

    private func menu(_ chosen: [RemoteEntry]) -> [FileMenuItem?] {
        guard !chosen.isEmpty else {
            return [
                FileMenuItem(title: tr("新建文件夹")) { begin(.folder, "") },
                FileMenuItem(title: tr("刷新")) { Task { await files.refresh() } },
            ]
        }
        var items: [FileMenuItem?] = [
            FileMenuItem(title: tr("下载")) { files.download(chosen, to: downloads) },
            FileMenuItem(title: tr("下载到…")) { chooseDestination(chosen) },
            nil,
        ]
        if chosen.count == 1 {
            items += [
                FileMenuItem(title: tr("重命名…")) { begin(.rename(chosen[0]), chosen[0].name) },
                FileMenuItem(title: tr("复制路径")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(chosen[0].path, forType: .string)
                },
                nil,
            ]
        }
        items.append(FileMenuItem(title: tr("删除…")) { confirmDeletion(chosen) })
        return items
    }

    private func confirmDeletion(_ chosen: [RemoteEntry]) {
        ui.confirmation = .init(
            title: chosen.count == 1 ? tr("删除「{0}」？", chosen[0].name) : tr("删除这 {0} 项？", chosen.count),
            message: tr("会从服务器上永久删除，没有废纸篓可以恢复。"), action: tr("删除")
        ) { Task { for entry in chosen { await files.delete(entry) } } }
    }

    // MARK: 底部

    private var actions: some View {
        HStack(spacing: 10) {
            Button { chooseFiles() } label: { Label(tr("上传"), systemImage: "arrow.up") }
                .buttonStyle(.secondary).disabled(files.path.isEmpty || files.destination != nil).accessibilityIdentifier("files.upload")
            Button { files.download(selected, to: downloads) } label: { Label(tr("下载"), systemImage: "arrow.down") }
                .buttonStyle(ThemeButton(tier: selection.isEmpty ? .secondary : .primary)).disabled(selection.isEmpty).accessibilityIdentifier("files.download")
            Spacer()
            Text(selection.isEmpty ? tr("{0} 项", files.entries.count) : tr("选中 {0} 项", selection.count))
                .font(Typeface.figure(11, .regular)).foregroundStyle(Palette.inkFaint)
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = tr("选择要上传的文件或文件夹")
        panel.prompt = tr("上传")
        if panel.runModal() == .OK { files.upload(panel.urls) }
    }

    private func chooseDestination(_ chosen: [RemoteEntry]) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = tr("下载到这里")
        if panel.runModal() == .OK, let folder = panel.url { files.download(chosen, to: folder) }
    }
}

/// 路径可以直接改，回车就去。
private struct PathField: View {
    let path: String
    let go: (String) -> Void
    @State private var text = ""

    var body: some View {
        TextField(tr("路径"), text: $text)
            .insetField(Typeface.code(12))
            .onSubmit { go(text) }
            .onAppear { text = path }
            .onChange(of: path) { text = path }
            .accessibilityIdentifier("files.path")
    }
}

// MARK: - 传输

private struct TransferList: View {
    let queue: TransferQueue

    var body: some View {
        if !queue.items.isEmpty {
            VStack(spacing: 0) {
                HStack {
                    Text(tr("传输")).font(Typeface.title(12, .medium)).foregroundStyle(Palette.inkSoft)
                    Spacer()
                    if queue.items.contains(where: { !$0.isActive && $0.state != .paused }) {
                        Button(tr("清掉已完成的")) { withAnimation(Motion.bubbleY) { queue.clearFinished() } }.buttonStyle(.quiet)
                    }
                }
                .padding(.leading, 18).padding(.trailing, 8).frame(height: 34)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(queue.items) { item in
                            TransferRow(item: item, queue: queue)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
                    .padding(.bottom, 8)
                }
                .frame(height: min(CGFloat(queue.items.count) * 42 + 8, 150))
            }
            .background { Palette.well }
            .animation(Motion.bubbleY, value: queue.items.map(\.id))
            .transition(.move(edge: .bottom))
        }
    }
}

private struct TransferRow: View {
    let item: Transfer
    let queue: TransferQueue
    @Environment(\.water) private var water

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 16).nudge(item.state, amount: 0.4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.name).font(Typeface.body(12)).lineLimit(1).truncationMode(.middle)
                    if item.isDirectory, item.files > 0 {
                        Text(tr("{0} 个文件", item.files)).font(Typeface.figure(10.5, .regular)).foregroundStyle(Palette.inkFaint).fixedSize()
                    }
                }
                if item.state == .running { bar } else {
                    Text(note).font(Typeface.body(10.5)).foregroundStyle(noteColor).lineLimit(1).help(note)
                        .accessibilityIdentifier("transfer.note.\(item.name)")
                }
            }
            Spacer(minLength: 0)
            if item.state == .running { Text(Format.speed(item.speed)).font(Typeface.figure(10.5)).foregroundStyle(Palette.inkSoft) }
            if item.isActive {
                button("pause.fill", tr("暂停")) { queue.pause(item.id) }
                button("xmark", tr("取消")) { queue.cancel(item.id) }
            } else if item.canResume {
                button("play.fill", tr("继续传")) { queue.resume(item.id) }
                button("xmark", tr("取消")) { queue.cancel(item.id) }
            } else if item.state == .done, item.direction == .download {
                Button { NSWorkspace.shared.activateFileViewerSelecting([item.localURL]) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.quiet).help(tr("在访达中显示")).accessibilityLabel(tr("在访达中显示"))
            }
        }
        .padding(.leading, 18).padding(.trailing, 8).frame(height: 42)
    }

    private func button(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 9, weight: .bold)) }
            .buttonStyle(.quiet).help(title).accessibilityLabel(title)
    }

    private var bar: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(water.colors.base.opacity(0.18))
                Capsule().fill(water.colors.base).frame(width: max(proxy.size.width * item.fraction, 3))
            }
        }
        .frame(height: 5)
        .animation(Motion.settle, value: item.fraction)
    }

    private var symbol: String {
        switch item.state {
        case .done: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .cancelled: "minus.circle"
        case .paused: "pause.circle.fill"
        case .waiting, .running: item.direction == .upload ? "arrow.up" : "arrow.down"
        }
    }

    private var tint: Color {
        switch item.state {
        case .done: Palette.calm
        case .failed: Palette.strained
        case .cancelled, .waiting, .paused: Palette.inkFaint
        case .running: water.colors.base
        }
    }

    private var noteColor: Color {
        if case .failed = item.state { return Palette.strained }
        return Palette.inkFaint
    }

    private var note: String {
        switch item.state {
        case .waiting: tr("排队中")
        case .paused: item.total > 0 ? tr("已暂停，传了 {0}", Format.percent(item.fraction)) : tr("上次没传完")
        case .running: ""
        case .done: Format.bytes(item.total)
        case .failed(let reason): reason
        case .cancelled: tr("已取消")
        }
    }
}
