import Foundation

public struct RemoteEntry: Identifiable, Equatable, Sendable {
    public var name: String
    public var path: String
    public var attributes: RemoteAttributes
    /// 符号链接指向文件夹时也为 true。
    public var isDirectory: Bool
    public var id: String { path }
}

/// 在 ssh 的 sftp 通道上说话的客户端。请求可以并发，按编号配对回应。
actor SFTPClient {
    private struct Response {
        var type: UInt8
        var body: SFTPReader
    }

    private let process: PipedProcess
    private var nextID: UInt32 = 1
    private var waiting: [UInt32: CheckedContinuation<Response, Error>] = [:]
    private var handshake: CheckedContinuation<Void, Error>?
    private var buffer = Data()
    private var outbox = Data()
    private var closed: SFTPError?

    private init(_ command: LaunchCommand) { process = PipedProcess(command) }

    static func open(_ command: LaunchCommand) async throws -> SFTPClient {
        let client = SFTPClient(command)
        try await client.begin()
        return client
    }

    private func begin() async throws {
        try process.start()
        let stream = process.output
        // 只弱引用自己：客户端被丢弃时进程随之结束。
        Task { [weak self] in
            for await chunk in stream { await self?.receive(chunk) }
            await self?.finish()
        }
        try await withCheckedThrowingContinuation { continuation in
            handshake = continuation
            var body = SFTPWriter()
            body.byte(SFTPType.initialize)
            body.uint32(3)
            send(body.data)
        }
    }

    deinit { process.stop() }

    func close() {
        process.stop()
        finish()
    }

    // MARK: 收发

    private func send(_ body: Data) {
        var packet = SFTPWriter()
        packet.bytes(body)
        // 同时发起的几个请求合成一次写出去，在路上就是一个来回。
        if outbox.isEmpty { Task { flush() } }
        outbox.append(packet.data)
    }

    private func flush() {
        process.write(outbox)
        outbox = Data()
    }

    private func receive(_ chunk: Data) {
        buffer.append(chunk)
        var start = buffer.startIndex
        while buffer.endIndex - start >= 4 {
            let length = buffer[start..<start + 4].reduce(0) { $0 << 8 | Int($1) }
            // 正常的包不会超过 256 KB；超了多半是登录脚本往输出里打了字。
            guard length > 0, length <= 1 << 20 else {
                closed = .local(tr("服务器的登录脚本输出了多余的内容，文件通道没法用"))
                process.stop()
                finish()
                return
            }
            guard buffer.endIndex - start >= 4 + length else { break }
            handle(Data(buffer[start + 4..<start + 4 + length]))
            start += 4 + length
        }
        buffer = Data(buffer[start...])
    }

    private func handle(_ packet: Data) {
        var reader = SFTPReader(packet)
        guard let type = try? reader.byte() else { return }
        if type == SFTPType.version {
            handshake?.resume()
            handshake = nil
            return
        }
        guard let id = try? reader.uint32(), let continuation = waiting.removeValue(forKey: id) else { return }
        continuation.resume(returning: Response(type: type, body: reader))
    }

    private func finish() {
        let detail = process.errorText.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
        let error = closed ?? .disconnected(detail.contains("subsystem request failed") ? tr("这台服务器没有开启 SFTP") : "")
        closed = error
        handshake?.resume(throwing: error)
        handshake = nil
        let pending = waiting
        waiting = [:]
        for continuation in pending.values { continuation.resume(throwing: error) }
    }

    private func request(_ type: UInt8, _ fill: (inout SFTPWriter) -> Void) async throws -> Response {
        if let closed { throw closed }
        let id = nextID
        nextID &+= 1
        var body = SFTPWriter()
        body.byte(type)
        body.uint32(id)
        fill(&body)
        let data = body.data
        return try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            send(data)
        }
    }

    private static func check(_ response: Response) throws {
        var body = response.body
        guard response.type == SFTPType.status else { throw SFTPError.malformed }
        let code = try body.uint32()
        if code != 0 { throw SFTPError(code: code, message: (try? body.string()) ?? "") }
    }

    /// 期待某一类回应；对方回的是状态时转成错误。
    private static func expect(_ type: UInt8, _ response: Response) throws -> SFTPReader {
        if response.type == type { return response.body }
        try check(response)
        throw SFTPError.malformed
    }

    // MARK: 操作

    func realpath(_ path: String) async throws -> String {
        var body = try Self.expect(SFTPType.name, await request(SFTPType.realpath) { $0.string(path) })
        guard try body.uint32() >= 1 else { throw SFTPError.malformed }
        return try body.string()
    }

    func stat(_ path: String) async throws -> RemoteAttributes {
        var body = try Self.expect(SFTPType.attributes, await request(SFTPType.stat) { $0.string(path) })
        return try body.attributes()
    }

    /// 列出目录，两个来回就够：打开一次，读一次。链接指向的是不是文件夹还不知道，见 `resolveLinks`。
    func list(_ path: String) async throws -> [RemoteEntry] {
        var opened = try Self.expect(SFTPType.handle, await request(SFTPType.opendir) { $0.string(path) })
        let handle = try opened.bytes()
        // 关闭的结果没人在意，不等它。
        defer { Task { try? await close(handle: handle) } }
        var entries: [RemoteEntry] = []
        // 一批一般是 100 项。一次要好几批，不等一批回来再要下一批；读完之后多要的会得到“没有了”。
        while true {
            let batches = await withTaskGroup(of: Result<[RemoteEntry], Error>.self) { group in
                for _ in 0..<8 {
                    group.addTask {
                        do { return .success(try await self.readBatch(handle, path)) } catch { return .failure(error) }
                    }
                }
                return await group.reduce(into: []) { $0.append($1) }
            }
            var failure: Error?
            var isDone = false
            for batch in batches {
                switch batch {
                case .success(let more): entries += more
                case .failure(SFTPError.endOfFile): isDone = true
                case .failure(let error): failure = error
                }
            }
            if isDone { return entries }
            if let failure { throw failure }
        }
    }

    private func readBatch(_ handle: Data, _ path: String) async throws -> [RemoteEntry] {
        var body = try Self.expect(SFTPType.name, await request(SFTPType.readdir) { $0.bytes(handle) })
        var entries: [RemoteEntry] = []
        for _ in 0..<(try body.uint32()) {
            let name = try body.string()
            _ = try body.bytes()
            let attributes = try body.attributes()
            // 名字里带斜杠的只可能是恶意服务器，想让下载写到别的地方去。
            guard name != ".", name != "..", !name.isEmpty, !name.contains("/"), !name.contains("\0") else { continue }
            entries.append(RemoteEntry(
                name: name, path: RemotePath.join(path, name), attributes: attributes, isDirectory: attributes.isDirectory))
        }
        return entries
    }

    /// 查清每个链接指向的是不是文件夹。一起问，不管多少个都是一个来回。
    func resolveLinks(_ entries: [RemoteEntry]) async -> [RemoteEntry] {
        let links = entries.filter(\.attributes.isSymlink).map(\.path)
        guard !links.isEmpty else { return entries }
        let folders = await withTaskGroup(of: String?.self) { group in
            for link in links { group.addTask { (try? await self.stat(link))?.isDirectory == true ? link : nil } }
            return await group.reduce(into: Set<String>()) { if let link = $1 { $0.insert(link) } }
        }
        return entries.map { entry in
            var entry = entry
            if entry.attributes.isSymlink { entry.isDirectory = folders.contains(entry.path) }
            return entry
        }
    }

    func makeDirectory(_ path: String) async throws {
        try Self.check(await request(SFTPType.mkdir) {
            $0.string(path)
            $0.attributes(permissions: nil)
        })
    }

    func remove(_ path: String) async throws { try Self.check(await request(SFTPType.remove) { $0.string(path) }) }
    func removeDirectory(_ path: String) async throws { try Self.check(await request(SFTPType.rmdir) { $0.string(path) }) }

    func rename(_ from: String, to: String) async throws {
        try Self.check(await request(SFTPType.rename) {
            $0.string(from)
            $0.string(to)
        })
    }

    func open(_ path: String, _ flags: SFTPOpenFlags, permissions: UInt32? = nil) async throws -> Data {
        var body = try Self.expect(SFTPType.handle, await request(SFTPType.open) {
            $0.string(path)
            $0.uint32(flags.rawValue)
            $0.attributes(permissions: permissions)
        })
        return try body.bytes()
    }

    func close(handle: Data) async throws { try Self.check(await request(SFTPType.close) { $0.bytes(handle) }) }

    /// 读到文件末尾时返回 nil。返回的可能比要的少。
    func read(_ handle: Data, at offset: UInt64, count: Int) async throws -> Data? {
        do {
            var body = try Self.expect(SFTPType.data, await request(SFTPType.read) {
                $0.bytes(handle)
                $0.uint64(offset)
                $0.uint32(UInt32(count))
            })
            return try body.bytes()
        } catch SFTPError.endOfFile {
            return nil
        }
    }

    func write(_ handle: Data, at offset: UInt64, _ data: Data) async throws {
        try Self.check(await request(SFTPType.write) {
            $0.bytes(handle)
            $0.uint64(offset)
            $0.bytes(data)
        })
    }
}

public enum RemotePath {
    public static func join(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("/") ? folder + name : folder + "/" + name
    }

    public static func parent(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/"), slash != path.startIndex else { return "/" }
        return String(path[..<slash])
    }

    /// macOS 上的文件名可能是拆开的 Unicode 写法，服务器一般用合成写法，不转换会看着同名却是两个文件。
    static func uploadName(_ url: URL) -> String { url.lastPathComponent.precomposedStringWithCanonicalMapping }

    public static func name(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? "/" }
}
