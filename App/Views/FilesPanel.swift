import AppKit
import SwellCore
import SwiftUI
import UniformTypeIdentifiers

struct FilesPanel: View {
    let files: FileBrowser
    @Environment(UIState.self) private var ui
    @State private var selection: Set<String> = []
    @State private var naming: Naming?
    @State private var name = ""
    @FocusState private var nameFocused: Bool

    private enum Naming: Equatable { case folder, rename(RemoteEntry) }

    private var downloads: URL { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0] }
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
        .animation(Motion.drawer, value: naming)
        .task { await files.openIfNeeded() }
        .onChange(of: files.path) { selection = [] }
    }

    // MARK: 顶部

    private var header: some View {
        VStack(spacing: 4) {
            PanelHeader(title: files.path.isEmpty ? tr("文件") : RemotePath.name(files.path)) {
                if files.isLoading { ProgressView().controlSize(.small).padding(.trailing, 6) }
                Button { Task { await files.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.quiet).help(tr("刷新")).accessibilityLabel(tr("刷新"))
                Menu {
                    Button(tr("新建文件夹")) { begin(.folder, "") }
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
                PathField(path: files.path) { target in Task { await files.open(target) } }
            }
            .padding(.leading, 10).padding(.trailing, 14).padding(.bottom, 8)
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
            Button(tr("取消")) { naming = nil }.buttonStyle(.quiet)
            Button(tr("好")) { finishNaming() }.buttonStyle(StreamButton(isCompact: true)).disabled(name.isEmpty)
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
        List(files.entries, selection: $selection) { entry in
            FileRow(entry: entry) { files.download([entry], to: downloads) }
                // 列表里要用 itemProvider：onDrag 会吞掉单击，行就选不中了。
                .itemProvider { promise(entry) }
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 8))
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 30)
        .contextMenu(forSelectionType: String.self) { ids in
            menu(files.entries.filter { ids.contains($0.id) })
        } primaryAction: { ids in
            // 双击文件夹是进入，双击文件是下载。
            let chosen = files.entries.filter { ids.contains($0.id) }
            if chosen.count == 1, chosen[0].isDirectory {
                Task { await files.open(chosen[0].path) }
            } else {
                files.download(chosen, to: downloads)
            }
        }
        .overlay {
            if files.entries.isEmpty, !files.isLoading, !files.path.isEmpty {
                Text(tr("空文件夹，把文件拖进来就能上传")).font(Typeface.body(12)).foregroundStyle(Palette.inkFaint)
            }
        }
        .accessibilityIdentifier("files.list")
    }

    @ViewBuilder private func menu(_ chosen: [RemoteEntry]) -> some View {
        if chosen.isEmpty {
            Button(tr("新建文件夹")) { begin(.folder, "") }
            Button(tr("刷新")) { Task { await files.refresh() } }
        } else {
            Button(tr("下载")) { files.download(chosen, to: downloads) }
            Button(tr("下载到…")) { chooseDestination(chosen) }
            if chosen.count == 1 {
                Divider()
                Button(tr("重命名…")) { begin(.rename(chosen[0]), chosen[0].name) }
                Button(tr("复制路径")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(chosen[0].path, forType: .string)
                }
            }
            Divider()
            Button(tr("删除…"), role: .destructive) { confirmDeletion(chosen) }
        }
    }

    private func confirmDeletion(_ chosen: [RemoteEntry]) {
        ui.confirmation = .init(
            title: chosen.count == 1 ? tr("删除「{0}」？", chosen[0].name) : tr("删除这 {0} 项？", chosen.count),
            message: tr("会从服务器上永久删除，没有废纸篓可以恢复。"), action: tr("删除")
        ) { Task { for entry in chosen { await files.delete(entry) } } }
    }

    /// 往访达拖时才开始下载。
    private func promise(_ entry: RemoteEntry) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = entry.name
        let type = entry.isDirectory ? UTType.folder : UTType(filenameExtension: (entry.name as NSString).pathExtension) ?? .data
        let files = files
        provider.registerFileRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { completion in
            Task { @MainActor in
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("swell-drag-\(UUID().uuidString)")
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let target = folder.appendingPathComponent(entry.name)
                    try await files.download(entry, exactlyTo: target)
                    completion(target, false, nil)
                } catch {
                    completion(nil, false, error)
                }
            }
            return nil
        }
        return provider
    }

    // MARK: 底部

    private var actions: some View {
        HStack(spacing: 8) {
            Button { chooseFiles() } label: { Label(tr("上传"), systemImage: "arrow.up") }
                .buttonStyle(StreamButton(isCompact: true)).disabled(files.path.isEmpty).accessibilityIdentifier("files.upload")
            Button { files.download(selected, to: downloads) } label: { Label(tr("下载"), systemImage: "arrow.down") }
                .buttonStyle(StreamButton(isCompact: true)).disabled(selection.isEmpty).accessibilityIdentifier("files.download")
            Spacer()
            Text(selection.isEmpty ? tr("{0} 项", files.entries.count) : tr("选中 {0} 项", selection.count))
                .font(Typeface.figure(11, .regular)).foregroundStyle(Palette.inkFaint)
        }
        .padding(12)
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

private struct FileRow: View {
    let entry: RemoteEntry
    let download: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).foregroundStyle(entry.isDirectory ? Palette.accent : Palette.inkFaint).frame(width: 18)
                .accessibilityHidden(true)
            Text(entry.name).lineLimit(1).truncationMode(.middle).accessibilityIdentifier("file.\(entry.name)")
            Spacer(minLength: 8)
            if isHovering {
                Button(action: download) { Image(systemName: "arrow.down.circle.fill") }
                    .buttonStyle(.quiet).help(tr("下载到“下载”文件夹")).accessibilityLabel(tr("下载"))
            } else {
                VStack(alignment: .trailing, spacing: 0) {
                    if !entry.isDirectory, let size = entry.attributes.size { Text(Format.bytes(Int64(size))) }
                    Text(Format.date(entry.attributes.modified))
                }
                .font(Typeface.figure(10, .regular)).foregroundStyle(Palette.inkFaint)
            }
        }
        .frame(height: 30)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }

    private var symbol: String {
        if entry.isDirectory { return "folder.fill" }
        return entry.attributes.isSymlink ? "arrow.up.forward.square" : "doc"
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
                    if queue.items.contains(where: { !$0.isActive }) {
                        Button(tr("清掉已完成的")) { withAnimation(Motion.trailing) { queue.clearFinished() } }.buttonStyle(.quiet)
                    }
                }
                .padding(.leading, 18).padding(.trailing, 8).frame(height: 34)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(queue.items) { item in
                            TransferRow(item: item) { queue.cancel(item.id) }
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
                    .padding(.bottom, 8)
                }
                .frame(height: min(CGFloat(queue.items.count) * 42 + 8, 150))
            }
            .background { Palette.bank.opacity(0.55) }
            .animation(Motion.trailing, value: queue.items.map(\.id))
            .transition(.move(edge: .bottom))
        }
    }
}

private struct TransferRow: View {
    let item: Transfer
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 16).nudge(item.state, amount: 0.4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(Typeface.body(12)).lineLimit(1).truncationMode(.middle)
                if item.state == .running { bar } else {
                    Text(note).font(Typeface.body(10.5)).foregroundStyle(noteColor).lineLimit(1).help(note)
                        .accessibilityIdentifier("transfer.note.\(item.name)")
                }
            }
            Spacer(minLength: 0)
            if item.state == .running { Text(Format.speed(item.speed)).font(Typeface.figure(10.5)).foregroundStyle(Palette.inkSoft) }
            if item.isActive {
                Button(action: cancel) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.quiet).accessibilityLabel(tr("取消"))
            } else if item.state == .done, let url = item.localURL {
                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.quiet).help(tr("在访达中显示")).accessibilityLabel(tr("在访达中显示"))
            }
        }
        .padding(.leading, 18).padding(.trailing, 8).frame(height: 42)
    }

    private var bar: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.accent.opacity(0.18))
                Capsule().fill(Palette.accent).frame(width: max(proxy.size.width * item.fraction, 3))
            }
        }
        .frame(height: 3)
        .animation(Motion.settle, value: item.fraction)
    }

    private var symbol: String {
        switch item.state {
        case .done: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .cancelled: "minus.circle"
        case .waiting, .running: item.direction == .upload ? "arrow.up" : "arrow.down"
        }
    }

    private var tint: Color {
        switch item.state {
        case .done: Palette.calm
        case .failed: Palette.strained
        case .cancelled, .waiting: Palette.inkFaint
        case .running: Palette.accent
        }
    }

    private var noteColor: Color {
        if case .failed = item.state { return Palette.strained }
        return Palette.inkFaint
    }

    private var note: String {
        switch item.state {
        case .waiting: tr("排队中")
        case .running: ""
        case .done: Format.bytes(item.total)
        case .failed(let reason): reason
        case .cancelled: tr("已取消")
        }
    }
}
