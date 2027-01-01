import Foundation
import Observation

/// 上传时发现同名文件，等用户决定。
public struct OverwriteRequest: Sendable {
    public enum Choice: Sendable { case replace, keepBoth, cancel }
    /// 已经存在的名字。
    public let names: [String]
    let files: [URL]
}

/// 浏览远端目录，发起上传下载。
@MainActor @Observable
public final class FileBrowser {
    public private(set) var path = ""
    /// 正在去、还没到的文件夹；界面先显示它，点了马上有反应。
    public private(set) var destination: String?
    public private(set) var isLoading = false
    public var problem: String?
    public private(set) var overwrite: OverwriteRequest?
    public var showsHidden = false { didSet { arrange() } }
    /// 文件夹在前，名字按访达的规则排。
    public private(set) var entries: [RemoteEntry] = []
    public let transfers: TransferQueue

    @ObservationIgnored private var all: [RemoteEntry] = [] { didSet { arrange() } }
    @ObservationIgnored private let client: () async throws -> SFTPClient
    /// 只认最后一次打开的目录，慢回来的旧结果丢掉。
    @ObservationIgnored private var visit = 0

    /// 看过的文件夹。再去时先显示记着的，同时到服务器核对。
    @ObservationIgnored private var seen: [String: (at: Date, entries: [RemoteEntry])] = [:]
    /// 提前去取的。
    @ObservationIgnored private var fetching: [String: Task<[RemoteEntry], Error>] = [:]
    /// 每改一次东西、每断一次线加一，用来丢掉在那之前取的。
    @ObservationIgnored private var edits = 0
    @ObservationIgnored private var warming: Task<Void, Never>?

    init(
        client: @escaping () async throws -> SFTPClient, transferClient: @escaping () async throws -> SFTPClient,
        unfinished: [TransferTicket], record: @escaping ([TransferTicket]) -> Void
    ) {
        self.client = client
        transfers = TransferQueue(client: transferClient, unfinished: unfinished, record: record)
    }

    /// 只在内容变了时排一次，文件多的时候界面才不卡。
    private func arrange() {
        entries = all.filter { showsHidden || !$0.name.hasPrefix(".") }.sorted {
            $0.isDirectory != $1.isDirectory ? $0.isDirectory : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    // MARK: 浏览

    /// 连上之后先在后台打开，用户点开面板时就已经好了。
    func warmUp() {
        warming = Task { if path.isEmpty { await open(".") } else { await refresh() } }
        transfers.resumeInterrupted()
    }

    /// 第一次打开时进入登录用户的主目录；之后停在原来的地方，先显示记着的，同时核对：终端里可能刚改过东西。
    public func openIfNeeded() async {
        await warming?.value
        guard !isLoading else { return }
        if path.isEmpty { return await open(".") }
        if let known = seen[path], Date().timeIntervalSince(known.at) < 2 { return }
        await refresh()
    }

    /// 用户写的路径：可能是相对的，也可能经过链接。
    public func open(_ target: String) async { await go(to: target, isExact: false) }
    public func open(_ entry: RemoteEntry) async { await go(to: entry.path, isExact: !entry.attributes.isSymlink) }
    public func goUp() async { await go(to: RemotePath.parent(path), isExact: true) }
    public func refresh() async { await go(to: path.isEmpty ? "." : path, isExact: !path.isEmpty, isRefresh: true) }

    /// 鼠标停在文件夹上，或者选中了它：多半要打开，先去取。
    public func prefetch(_ entry: RemoteEntry) {
        let path = entry.path
        guard entry.isDirectory, !entry.attributes.isSymlink, seen[path] == nil, fetching[path] == nil, fetching.count < 3 else { return }
        let mine = edits
        fetching[path] = Task {
            defer { fetching[path] = nil }
            let client = try await client()
            let entries = await client.resolveLinks(try await client.list(path))
            if mine == edits { remember(path, entries) }
            return entries
        }
    }

    /// `isExact`：路径是服务器给过的真实路径，不用再查。
    private func go(to target: String, isExact: Bool, isRefresh: Bool = false) async {
        visit += 1
        let mine = visit
        let before = (path, all)
        isLoading = true
        destination = nil
        if isExact, !isRefresh, let known = seen[target] {
            show(target, known.entries)
            // 刚取回来的就不用再问一遍。
            if Date().timeIntervalSince(known.at) < 2 {
                problem = nil
                isLoading = false
                return
            }
        } else if !isRefresh, target != "." {
            destination = target
        }
        do {
            let client = try await client()
            let real: String
            var list: [RemoteEntry]
            if isExact {
                real = target
                if !isRefresh, let early = fetching[target] {
                    list = try await early.value
                } else {
                    list = try await client.list(target)
                }
            } else {
                // 一边查真实路径一边列，省一个来回。
                async let name = client.realpath(target)
                async let entries = client.list(target)
                real = try await name
                list = try await entries
                for index in list.indices { list[index].path = RemotePath.join(real, list[index].name) }
            }
            guard mine == visit else { return }
            // 列表先给用户看，链接指向什么随后补上；上次查过的先沿用，免得它在列表里跳来跳去。
            let linked = Set((seen[real]?.entries ?? []).filter { $0.attributes.isSymlink && $0.isDirectory }.map(\.path))
            for index in list.indices where linked.contains(list[index].path) { list[index].isDirectory = true }
            show(real, list)
            problem = nil
            destination = nil
            list = await client.resolveLinks(list)
            guard mine == visit else { return }
            show(real, list)
            remember(real, list)
        } catch {
            guard mine == visit else { return }
            (path, all) = before
            seen[target] = nil
            destination = nil
            problem = error.localizedDescription
        }
        isLoading = false
    }

    private func show(_ path: String, _ entries: [RemoteEntry]) {
        self.path = path
        // 内容没变就不动它，免得列表闪一下。
        if all != entries { all = entries }
    }

    private func remember(_ path: String, _ entries: [RemoteEntry]) {
        if seen.count >= 200 { seen = [:] }
        seen[path] = (Date(), entries)
    }

    // MARK: 修改

    public func makeFolder(_ name: String) async {
        await change { try await $0.makeDirectory(RemotePath.join(self.path, try Self.checked(name))) }
    }

    public func rename(_ entry: RemoteEntry, to name: String) async {
        guard name != entry.name else { return }
        await change { try await $0.rename(entry.path, to: RemotePath.join(RemotePath.parent(entry.path), try Self.checked(name))) }
    }

    /// 永久删除，服务器上没有废纸篓。界面必须先让用户确认。
    public func delete(_ entry: RemoteEntry) async { await change { try await Self.delete(entry, $0) } }

    private static func delete(_ entry: RemoteEntry, _ client: SFTPClient) async throws {
        // 链接只删链接本身，不碰它指向的内容。
        guard entry.isDirectory, !entry.attributes.isSymlink else { return try await client.remove(entry.path) }
        for child in try await client.list(entry.path) { try await delete(child, client) }
        try await client.removeDirectory(entry.path)
    }

    private static func checked(_ name: String) throws -> String {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else { throw SFTPError.local(tr("这个名字不能用")) }
        return name
    }

    private func change(_ work: (SFTPClient) async throws -> Void) async {
        var failure: String?
        do { try await work(try await client()) } catch { failure = error.localizedDescription }
        seen = [:]
        fetching = [:]
        edits += 1
        await refresh()
        if let failure { problem = failure }
    }

    // MARK: 传输

    public func upload(_ files: [URL]) {
        guard !path.isEmpty, !files.isEmpty else { return }
        // 还在打开文件夹时，手上的列表可能是旧的，认不出重名。等它打开了再传。
        guard !isLoading else {
            let wanted = destination ?? path
            Task {
                while isLoading { try? await Task.sleep(for: .milliseconds(50)) }
                if path == wanted { upload(files) } else { problem = tr("文件夹没有打开，所以没有上传。请再拖一次。") }
            }
            return
        }
        let existing = Set(all.map(\.name))
        let clashes = files.map(RemotePath.uploadName).filter(existing.contains)
        if clashes.isEmpty { start(files, renaming: false) } else { overwrite = OverwriteRequest(names: clashes, files: files) }
    }

    public func resolveOverwrite(_ choice: OverwriteRequest.Choice) {
        guard let request = overwrite else { return }
        overwrite = nil
        if choice != .cancel { start(request.files, renaming: choice == .keepBoth) }
    }

    private func start(_ files: [URL], renaming: Bool) {
        var taken = Set(all.map(\.name))
        for file in files {
            var name = RemotePath.uploadName(file)
            if renaming { name = Self.free(name) { taken.contains($0) } }
            taken.insert(name)
            let folder = path
            transfers.upload(file, to: RemotePath.join(folder, name)) { [weak self] in
                guard let self, self.path == folder else { return }
                Task { await self.refresh() }
            }
        }
    }

    /// 下载到一个本机文件夹，重名时自动加序号。
    public func download(_ entries: [RemoteEntry], to folder: URL) {
        var taken: Set<String> = []
        for entry in entries {
            let name = Self.free(entry.name) {
                let url = folder.appendingPathComponent($0)
                // 正要写到那里的也算占着，否则同一个文件点两次，两次下载会写进同一个地方。
                return taken.contains($0) || FileManager.default.fileExists(atPath: url.path) || transfers.isWriting(to: url)
            }
            taken.insert(name)
            transfers.download(entry, to: folder.appendingPathComponent(name))
        }
    }

    /// 下载到指定位置并等它完成。拖到访达时用。
    public func download(_ entry: RemoteEntry, exactlyTo url: URL) async throws {
        await withCheckedContinuation { continuation in
            // 暂停之后再续传，还会再结束一次；访达只等第一次。
            var waiting: CheckedContinuation<Void, Never>? = continuation
            transfers.download(entry, to: url) {
                waiting?.resume()
                waiting = nil
            }
        }
        guard FileManager.default.fileExists(atPath: url.path) else { throw SFTPError.local(tr("没有下载完成")) }
    }

    /// “a.txt” 已存在时给出 “a 2.txt”。
    static func free(_ name: String, isTaken: (String) -> Bool) -> String {
        guard isTaken(name) else { return name }
        let dot = name.lastIndex(of: ".").flatMap { $0 == name.startIndex ? nil : $0 } ?? name.endIndex
        var number = 2
        while true {
            let candidate = "\(name[..<dot]) \(number)\(name[dot...])"
            if !isTaken(candidate) { return candidate }
            number += 1
        }
    }

    func reset() {
        transfers.suspend()
        all = []
        seen = [:]
        fetching.values.forEach { $0.cancel() }
        fetching = [:]
        edits += 1
        warming = nil
        destination = nil
        overwrite = nil
        problem = nil
        isLoading = false
        visit += 1
    }
}
