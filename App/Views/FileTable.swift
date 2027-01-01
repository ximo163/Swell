import AppKit
import SwellCore
import SwiftUI
import UniformTypeIdentifiers

/// 文件列表的右键菜单项；nil 表示分隔线。
struct FileMenuItem {
    let title: String
    let action: () -> Void
}

/// 文件列表。用 AppKit 的表格而不是 SwiftUI 的 `List`：
/// 访达只认 AppKit 的“文件承诺”，`List` 给的拖拽数据拖不出去；选中的底色在 `List` 里也改不了。
struct FileTable: NSViewRepresentable {
    let entries: [RemoteEntry]
    /// 大小和时间的写法跟着语言变，所以换语言时也要重画。
    let language: Language
    let water: Tint
    @Binding var selection: Set<String>
    /// 双击或回车。
    let open: ([RemoteEntry]) -> Void
    let download: ([RemoteEntry]) -> Void
    /// 拖到访达后，把内容写到它指定的位置。
    let fulfil: (RemoteEntry, URL) async throws -> Void
    /// 鼠标停在上面，或者选中了它。
    let peek: (RemoteEntry) -> Void
    let menu: ([RemoteEntry]) -> [FileMenuItem?]

    func makeCoordinator() -> FileTableCoordinator { FileTableCoordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = FileTableView()
        let column = NSTableColumn(identifier: .init("name"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = .clear
        table.style = .plain
        table.rowHeight = 40
        table.intercellSpacing = .zero
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setDraggingSourceOperationMask([], forLocal: true)
        table.setAccessibilityIdentifier("files.list")
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(FileTableCoordinator.openClicked)
        table.onReturn = { [weak coordinator = context.coordinator] in coordinator?.openSelected() }
        let menu = NSMenu()
        menu.delegate = context.coordinator
        table.menu = menu
        context.coordinator.table = table

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) { context.coordinator.update(self) }
}

final class FileTableView: NSTableView {
    var onReturn: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        // 36 是回车，76 是小键盘的回车。
        if event.keyCode == 36 || event.keyCode == 76 { onReturn?() } else { super.keyDown(with: event) }
    }
}

@MainActor
final class FileTableCoordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSFilePromiseProviderDelegate {
    weak var table: NSTableView?
    private var parent: FileTable
    private var entries: [RemoteEntry] = []
    private var language: Language?
    private var water = Tint.stream
    private var menuActions: [() -> Void] = []
    /// 我们自己在改选中项时，不要再回写给 SwiftUI。
    private var isSyncing = false
    private let promiseQueue = OperationQueue()

    init(_ parent: FileTable) { self.parent = parent }

    func update(_ parent: FileTable) {
        self.parent = parent
        guard let table else { return }
        isSyncing = true
        defer { isSyncing = false }
        if entries != parent.entries || language != parent.language || water != parent.water {
            entries = parent.entries
            language = parent.language
            water = parent.water
            table.reloadData()
        }
        let wanted = IndexSet(entries.indices.filter { parent.selection.contains(entries[$0].id) })
        if table.selectedRowIndexes != wanted { table.selectRowIndexes(wanted, byExtendingSelection: false) }
    }

    private func picked(_ rows: IndexSet) -> [RemoteEntry] { rows.filter(entries.indices.contains).map { entries[$0] } }

    // MARK: 内容

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("file")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? FileCell ?? FileCell()
        cell.identifier = id
        let entry = entries[row]
        cell.show(entry, water) { [weak self] in self?.parent.download([entry]) } onPeek: { [weak self] in self?.parent.peek(entry) }
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = FileRowView()
        view.tint = water.colors.baseNS
        return view
    }

    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? { entries[row].name }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncing, let table else { return }
        let chosen = picked(table.selectedRowIndexes)
        parent.selection = Set(chosen.map(\.id))
        if chosen.count == 1 { parent.peek(chosen[0]) }
    }

    // MARK: 打开和菜单

    @objc func openClicked() {
        guard let row = table?.clickedRow, entries.indices.contains(row) else { return }
        parent.open([entries[row]])
    }

    func openSelected() {
        guard let table else { return }
        let chosen = picked(table.selectedRowIndexes)
        if !chosen.isEmpty { parent.open(chosen) }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menuActions = []
        guard let table else { return }
        // 右键点在选中的行上，作用于全部选中的；点在别处，只作用于那一行。
        let row = table.clickedRow
        let rows = row < 0 ? IndexSet() : table.selectedRowIndexes.contains(row) ? table.selectedRowIndexes : IndexSet(integer: row)
        for item in parent.menu(picked(rows)) {
            guard let item else {
                menu.addItem(.separator())
                continue
            }
            let entry = NSMenuItem(title: item.title, action: #selector(runMenuItem(_:)), keyEquivalent: "")
            entry.target = self
            entry.tag = menuActions.count
            menuActions.append(item.action)
            menu.addItem(entry)
        }
    }

    @objc private func runMenuItem(_ sender: NSMenuItem) { menuActions[sender.tag]() }

    // MARK: 拖到访达

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let entry = entries[row]
        var type = entry.isDirectory ? UTType.folder : UTType(filenameExtension: (entry.name as NSString).pathExtension) ?? .data
        // 不认识的扩展名会得到临时编出来的类型，访达不一定接受。
        if type.isDynamic { type = .data }
        let provider = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
        provider.userInfo = entry
        return provider
    }

    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        (provider.userInfo as? RemoteEntry)?.name ?? "file"
    }

    nonisolated func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { promiseQueue }

    nonisolated func filePromiseProvider(
        _ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void
    ) {
        guard let entry = provider.userInfo as? RemoteEntry else { return completionHandler(CocoaError(.fileNoSuchFile)) }
        Task { @MainActor in
            do {
                try await parent.fulfil(entry, url)
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
        }
    }
}

/// 选中的底色：和界面同一种水色，不用系统的蓝。
private final class FileRowView: NSTableRowView {
    var tint = NSColor.controlAccentColor

    // 不让系统把选中行的文字反白。
    override var isEmphasized: Bool {
        get { false }
        set {}
    }

    override func drawSelection(in dirtyRect: NSRect) {
        tint.withAlphaComponent(0.17).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 10, dy: 1), xRadius: 13, yRadius: 13).fill()
    }
}

/// 图标底下的圆角小块。自己画而不用图层，颜色才会跟着深浅模式变。
private final class TileView: NSView {
    var color = NSColor.clear { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
    }
}

/// 一行：图标、名字、大小和时间；鼠标移上来时右边换成下载按钮。
private final class FileCell: NSTableCellView {
    private let icon = NSImageView()
    private let tile = TileView()
    private let name = NSTextField(labelWithString: "")
    private let size = NSTextField(labelWithString: "")
    private let date = NSTextField(labelWithString: "")
    private let button = NSButton()
    private var onDownload: () -> Void = {}
    private var onPeek: () -> Void = {}

    init() {
        super.init(frame: .zero)
        icon.symbolConfiguration = .init(pointSize: 13, weight: .regular)
        icon.setAccessibilityElement(false)
        name.font = .systemFont(ofSize: 13, weight: .medium)
        name.textColor = Palette.inkNS
        name.lineBreakMode = .byTruncatingMiddle
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for label in [size, date] {
            label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
            label.textColor = Palette.inkFaintNS
            label.alignment = .right
        }
        let details = NSStackView(views: [size, date])
        details.orientation = .vertical
        details.alignment = .trailing
        details.spacing = 0
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(download)
        button.isHidden = true

        for view in [tile, icon, name, details, button] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            view.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            tile.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            tile.widthAnchor.constraint(equalToConstant: 28),
            tile.heightAnchor.constraint(equalToConstant: 28),
            icon.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            name.leadingAnchor.constraint(equalTo: tile.trailingAnchor, constant: 11),
            details.leadingAnchor.constraint(greaterThanOrEqualTo: name.trailingAnchor, constant: 8),
            details.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            button.widthAnchor.constraint(equalToConstant: 26),
            button.heightAnchor.constraint(equalToConstant: 26),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    func show(_ entry: RemoteEntry, _ water: Tint, onDownload: @escaping () -> Void, onPeek: @escaping () -> Void) {
        self.onDownload = onDownload
        self.onPeek = onPeek
        let symbol = entry.isDirectory ? "folder.fill" : entry.attributes.isSymlink ? "arrow.up.forward.square" : "doc"
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = entry.isDirectory ? water.colors.inkNS : Palette.inkFaintNS
        tile.color = entry.isDirectory ? water.colors.baseNS.withAlphaComponent(0.16) : Palette.inkNS.withAlphaComponent(0.06)
        button.contentTintColor = water.colors.baseNS
        name.stringValue = entry.name
        name.toolTip = entry.name
        name.setAccessibilityIdentifier("file.\(entry.name)")
        size.stringValue = entry.isDirectory ? "" : entry.attributes.size.map { Format.bytes(Int64($0)) } ?? ""
        size.isHidden = size.stringValue.isEmpty
        date.stringValue = Format.date(entry.attributes.modified)
        button.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: tr("下载"))
        button.toolTip = tr("下载到“下载”文件夹")
        setHovering(false)
    }

    private func setHovering(_ isHovering: Bool) {
        button.isHidden = !isHovering
        date.alphaValue = isHovering ? 0 : 1
        size.alphaValue = isHovering ? 0 : 1
    }

    override func mouseEntered(with event: NSEvent) {
        setHovering(true)
        // 停一下才算，扫过去的不算。
        perform(#selector(peek), with: nil, afterDelay: 0.12)
    }

    override func mouseExited(with event: NSEvent) {
        setHovering(false)
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(peek), object: nil)
    }

    @objc private func peek() { onPeek() }
    @objc private func download() { onDownload() }
}
