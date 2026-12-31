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
    public private(set) var isLoading = false
    public var problem: String?
    public private(set) var overwrite: OverwriteRequest?
    public var showsHidden = false
    public let transfers: TransferQueue

    private var all: [RemoteEntry] = []
    @ObservationIgnored private let client: () async throws -> SFTPClient
    /// 只认最后一次打开的目录，慢回来的旧结果丢掉。
    @ObservationIgnored private var visit = 0

    init(client: @escaping () async throws -> SFTPClient) {
        self.client = client
        transfers = TransferQueue(client: client)
    }

    /// 文件夹在前，名字按访达的规则排。
    public var entries: [RemoteEntry] {
        all.filter { showsHidden || !$0.name.hasPrefix(".") }.sorted {
            $0.isDirectory != $1.isDirectory ? $0.isDirectory : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    // MARK: 浏览

    /// 第一次打开时进入登录用户的主目录；之后停在原来的地方。
    public func openIfNeeded() async {
        if path.isEmpty { await open(".") } else if all.isEmpty { await refresh() }
    }

    public func open(_ target: String) async {
        visit += 1
        let mine = visit
        isLoading = true
        do {
            let client = try await client()
            let real = try await client.realpath(target)
            let list = try await client.list(real)
            guard mine == visit else { return }
            path = real
            all = list
            problem = nil
        } catch {
            guard mine == visit else { return }
            problem = error.localizedDescription
        }
        isLoading = false
    }

    public func refresh() async { await open(path.isEmpty ? "." : path) }
    public func goUp() async { await open(RemotePath.parent(path)) }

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
        await refresh()
        if let failure { problem = failure }
    }

    // MARK: 传输

    public func upload(_ files: [URL]) {
        guard !path.isEmpty, !files.isEmpty else { return }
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
                taken.contains($0) || FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
            }
            taken.insert(name)
            transfers.download(entry, to: folder.appendingPathComponent(name))
        }
    }

    /// 下载到指定位置并等它完成。拖到访达时用。
    public func download(_ entry: RemoteEntry, exactlyTo url: URL) async throws {
        await withCheckedContinuation { continuation in
            transfers.download(entry, to: url) { continuation.resume() }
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
        transfers.cancelAll()
        all = []
        overwrite = nil
        problem = nil
        isLoading = false
        visit += 1
    }
}
