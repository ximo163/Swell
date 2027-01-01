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
    /// 已经发出、还没人来取结果的请求；先到的回应存在 `early` 里。
    private var started: Set<UInt32> = []
    private var early: [UInt32: Response] = [:]
    /// 服务器声明支持的扩展。
    private var extensions: Set<String> = []
    /// 同时打开的小文件。macOS 上一个进程默认只能开 256 个，两个传输一起跑也不能超。
    private let slots = Gate(100)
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
            _ = try? reader.uint32()
            while let name = try? reader.string(), (try? reader.bytes()) != nil { extensions.insert(name) }
            handshake?.resume()
            handshake = nil
            return
        }
        guard let id = try? reader.uint32() else { return }
        let response = Response(type: type, body: reader)
        if let continuation = waiting.removeValue(forKey: id) {
            continuation.resume(returning: response)
        } else if started.contains(id) {
            early[id] = response
        }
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

    var isClosed: Bool { closed != nil }

    private func request(_ type: UInt8, _ fill: (inout SFTPWriter) -> Void) async throws -> Response {
        try await result(of: try start(type, fill))
    }

    /// 只发出去，不等。之后用 `result(of:)` 取结果，或者用 `abandon` 说明不要了。
    private func start(_ type: UInt8, _ fill: (inout SFTPWriter) -> Void) throws -> UInt32 {
        if let closed { throw closed }
        let id = nextID
        nextID &+= 1
        var body = SFTPWriter()
        body.byte(type)
        body.uint32(id)
        fill(&body)
        started.insert(id)
        send(body.data)
        return id
    }

    private func result(of id: UInt32) async throws -> Response {
        started.remove(id)
        if let response = early.removeValue(forKey: id) { return response }
        if let closed { throw closed }
        return try await withCheckedThrowingContinuation { waiting[id] = $0 }
    }

    /// 这些请求的结果不要了，回来就丢掉。
    func abandon(_ ids: [UInt32]) {
        started.subtract(ids)
        for id in ids { early[id] = nil }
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
        let targets = await stats(entries.filter(\.attributes.isSymlink).map(\.path))
        return entries.map { entry in
            var entry = entry
            if entry.attributes.isSymlink { entry.isDirectory = targets[entry.path]?.isDirectory ?? false }
            return entry
        }
    }

    /// 一起问，问不到的（比如断掉的链接）不在结果里。
    func stats(_ paths: [String]) async -> [String: RemoteAttributes] {
        var found: [String: RemoteAttributes] = [:]
        for first in stride(from: 0, to: paths.count, by: 256) {
            let asked = paths[first..<min(first + 256, paths.count)].map { path in
                (path, try? start(SFTPType.stat) { $0.string(path) })
            }
            for (path, id) in asked {
                guard let id, let response = try? await result(of: id), var body = try? Self.expect(SFTPType.attributes, response) else { continue }
                found[path] = try? body.attributes()
            }
        }
        return found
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

    // MARK: 一起在途

    func startRead(_ handle: Data, at offset: UInt64, count: Int) throws -> UInt32 {
        try start(SFTPType.read) {
            $0.bytes(handle)
            $0.uint64(offset)
            $0.uint32(UInt32(count))
        }
    }

    /// 读到文件末尾时返回 nil。返回的可能比要的少。
    func finishRead(_ id: UInt32) async throws -> Data? {
        do {
            var body = try Self.expect(SFTPType.data, await result(of: id))
            return try body.bytes()
        } catch SFTPError.endOfFile {
            return nil
        }
    }

    func startWrite(_ handle: Data, at offset: UInt64, _ data: Data) throws -> UInt32 {
        try start(SFTPType.write) {
            $0.bytes(handle)
            $0.uint64(offset)
            $0.bytes(data)
        }
    }

    func finishWrite(_ id: UInt32) async throws { try Self.check(await result(of: id)) }

    /// 关闭，不等结果。
    func closeQuietly(_ handle: Data) {
        if let id = try? start(SFTPType.close, { $0.bytes(handle) }) { abandon([id]) }
    }

    func setModified(_ handle: Data, _ date: Date) async throws {
        try Self.check(await request(SFTPType.fsetstat) {
            $0.bytes(handle)
            $0.times(date)
        })
    }

    /// 两个来回读完一个小文件：打开；读和关闭一起发。
    /// 读到的和 `size` 对不上时返回 nil，由调用方按大文件那样一块一块读。
    func readSmall(_ path: String, size: UInt64) async throws -> Data? {
        await slots.enter()
        defer { Task { await slots.leave() } }
        let handle = try await open(path, .read)
        var reads: [UInt32] = []
        do {
            // 最后一块多要一个字节，看得出文件是不是比自称的长。
            var offset: UInt64 = 0
            repeat {
                let rest = size - offset
                let count = min(rest, UInt64(FileCopier.chunk))
                reads.append(try startRead(handle, at: offset, count: Int(count) + (count == rest ? 1 : 0)))
                offset += count
            } while offset < size
            closeQuietly(handle)
            var data = Data()
            while let id = reads.first {
                let part = try await finishRead(id)
                reads.removeFirst()
                if let part { data.append(part) }
            }
            return UInt64(data.count) == size ? data : nil
        } catch {
            abandon(reads)
            throw error
        }
    }

    /// 两个来回写完一个小文件：打开；写、改时间、关闭一起发。
    func writeSmall(_ path: String, _ data: Data, permissions: UInt32, modified: Date) async throws {
        await slots.enter()
        defer { Task { await slots.leave() } }
        let handle = try await open(path, [.write, .create, .truncate], permissions: permissions)
        var writes: [UInt32] = []
        for offset in stride(from: 0, to: data.count, by: FileCopier.chunk) {
            let part = data.dropFirst(offset).prefix(FileCopier.chunk)
            writes.append(try startWrite(handle, at: UInt64(offset), Data(part)))
        }
        // 改不了时间不算失败，只是下次续传时要重新传这个文件。
        let stamp = try start(SFTPType.fsetstat) {
            $0.bytes(handle)
            $0.times(modified)
        }
        abandon([stamp])
        writes.append(try start(SFTPType.close) { $0.bytes(handle) })
        do {
            while let id = writes.first {
                try await finishWrite(id)
                writes.removeFirst()
            }
        } catch {
            abandon(writes)
            throw error
        }
    }

    /// 那个文件夹所在的磁盘还剩多少、一共多少字节。服务器不支持查时为 nil。
    func space(at path: String) async -> (free: Int64, capacity: Int64)? {
        let name = "statvfs@openssh.com"
        guard extensions.contains(name) else { return nil }
        guard let response = try? await request(SFTPType.extended, {
            $0.string(name)
            $0.string(path)
        }), var body = try? Self.expect(SFTPType.extendedReply, response) else { return nil }
        // 依次是：块大小、基本块大小、总块数、空闲块数、普通用户可用的块数。
        let numbers = (0..<5).compactMap { _ in try? body.uint64() }
        guard numbers.count == 5 else { return nil }
        func bytes(_ blocks: UInt64) -> Int64 {
            let (value, overflow) = numbers[1].multipliedReportingOverflow(by: blocks)
            return overflow ? .max : Int64(clamping: value)
        }
        return (bytes(numbers[4]), bytes(numbers[2]))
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
