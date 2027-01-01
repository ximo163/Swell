import Foundation

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// 传输的计数，传输线程写、界面定时读。
final class ProgressMeter: Sendable {
    private let counts = Locked((done: Int64(0), total: Int64(0), files: 0, moved: Int64(0)))
    func add(_ bytes: Int) {
        counts.with {
            $0.done += Int64(bytes)
            $0.moved += Int64(bytes)
        }
    }
    /// 上次已经传好的：算进度，不算速度。
    func skip(_ bytes: UInt64) { counts.with { $0.done += Int64(bytes) } }
    func grow(_ bytes: Int64) { counts.with { $0.total += bytes } }
    func finishFile() { counts.with { $0.files += 1 } }
    var value: (done: Int64, total: Int64, files: Int, moved: Int64) { counts.with { $0 } }
}

/// 限制同时进行的数量，免得压垮服务器，也免得占太多内存。
actor Gate {
    private var free: Int
    private var line: [CheckedContinuation<Void, Never>] = []

    init(_ limit: Int) { free = limit }

    func enter() async {
        if free > 0 { free -= 1 } else { await withCheckedContinuation { line.append($0) } }
    }

    /// 有空位才进，不等。
    func tryEnter() -> Bool {
        guard free > 0 else { return false }
        free -= 1
        return true
    }

    func leave(_ count: Int = 1) {
        for _ in 0..<count { if line.isEmpty { free += 1 } else { line.removeFirst().resume() } }
    }
}

/// 一个文件或一整个文件夹的上传下载。
///
/// 只用 SFTP 读写文件本身：不在服务器上打包、压缩、生成任何临时文件，也不另外启动程序。
/// 快在“同时在途”：小文件很多个一起走，大文件切成小块一起走。同时的数量都有上限。
struct FileCopier: Sendable {
    let client: SFTPClient
    let meter: ProgressMeter
    /// 接着上次的传：已经传好的跳过，传了一半的从断的地方继续。
    var isResuming = false
    /// 中途停下时，要不要留着传了一半的。用户取消时为 false。
    var keepsPartial: @Sendable () -> Bool = { true }

    static let chunk = 32 * 1024
    /// 一个大文件同时在途的块数。
    private static let window = 64
    /// 不超过这么大的文件，打开之后把读写和关闭一次发完，两个来回就传好。
    private static let small: UInt64 = 128 * 1024
    /// 同时处理的文件数。真正同时打开的由 `SFTPClient.slots` 管着。
    private static let files = 128

    /// 大文件的块合起来的上限，4 MB。
    private let blocks = Gate(128)
    /// 大文件一次只传几个，断了也只留下几个半截的。
    private let large = Gate(4)
    private let skipped = Skipped()

    init(client: SFTPClient, meter: ProgressMeter, isResuming: Bool = false, keepsPartial: @escaping @Sendable () -> Bool = { true }) {
        self.client = client
        self.meter = meter
        self.isResuming = isResuming
        self.keepsPartial = keepsPartial
    }

    // MARK: 下载

    func download(_ path: String, isDirectory: Bool, to local: URL) async throws {
        if isDirectory {
            try await downloadFolder(path, to: local)
        } else {
            let attributes = try await client.stat(path)
            meter.grow(Int64(attributes.size ?? 0))
            try await downloadFile(path, attributes, to: local)
        }
    }

    private struct RemoteFile: Sendable {
        var path: String
        var attributes: RemoteAttributes
        var local: URL
    }

    private struct RemoteFolder: Sendable {
        var path: String
        var local: URL
    }

    /// 一边列目录一边传。
    private func downloadFolder(_ path: String, to local: URL) async throws {
        enum Step: Sendable { case listed([RemoteFolder], [RemoteFile]), copied }
        try await withThrowingTaskGroup(of: Step.self) { group in
            var folders = [RemoteFolder(path: path, local: local)]
            var waiting: [RemoteFile] = []
            var running = 0
            var listing = 0
            while true {
                try Task.checkCancellation()
                while running < Self.files {
                    // 列目录走在前面，早点知道一共有多少；但不攒太多，几百万个文件时也不会撑爆内存。
                    if listing < 8, waiting.count < 50_000, let folder = folders.popLast() {
                        listing += 1
                        let isRoot = folder.path == path
                        group.addTask {
                            var found: ([RemoteFolder], [RemoteFile]) = ([], [])
                            try await skipped.allowing(folder.path, when: !isRoot) { found = try await contents(of: folder) }
                            return .listed(found.0, found.1)
                        }
                    } else if let file = waiting.popLast() {
                        group.addTask {
                            try await skipped.allowing(file.path) { try await downloadFile(file.path, file.attributes, to: file.local) }
                            return .copied
                        }
                    } else {
                        break
                    }
                    running += 1
                }
                guard let step = try await group.next() else { break }
                running -= 1
                if case .listed(let more, let files) = step {
                    listing -= 1
                    folders += more
                    waiting += files
                }
            }
        }
        try skipped.report()
    }

    private func contents(of folder: RemoteFolder) async throws -> ([RemoteFolder], [RemoteFile]) {
        let entries = try await client.list(folder.path)
        try FileManager.default.createDirectory(at: folder.local, withIntermediateDirectories: true)
        // 链接指向文件才跟；指向文件夹的可能绕回上级，断掉的没有内容可下。
        let targets = await client.stats(entries.filter(\.attributes.isSymlink).map(\.path))
        var folders: [RemoteFolder] = []
        var files: [RemoteFile] = []
        for entry in entries {
            let local = folder.local.appendingPathComponent(entry.name)
            if entry.attributes.isDirectory {
                folders.append(RemoteFolder(path: entry.path, local: local))
            } else if let attributes = entry.attributes.isSymlink ? targets[entry.path] : entry.attributes, attributes.isRegularFile {
                files.append(RemoteFile(path: entry.path, attributes: attributes, local: local))
            }
        }
        meter.grow(files.reduce(0) { $0 + Int64($1.attributes.size ?? 0) })
        return (folders, files)
    }

    /// 先写到旁边的临时文件，完整了再改名，不会留下看似完整的半截文件。
    private func downloadFile(_ path: String, _ attributes: RemoteAttributes, to local: URL) async throws {
        try Task.checkCancellation()
        let size = attributes.size ?? 0
        if isResuming, let existing = try? Glue.info(local), existing.size == Int64(size), existing.matches(attributes.modified) {
            meter.skip(size)
            meter.finishFile()
            return
        }
        let partial = Partial(local, of: path, attributes)
        if size <= Self.small, let data = try await client.readSmall(path, size: size) {
            let descriptor = try partial.open(attributes, keeping: false)
            do {
                try Glue.write(descriptor, data, at: 0)
            } catch {
                close(descriptor)
                unlink(partial.path)
                throw error
            }
            meter.add(data.count)
            try partial.finish(descriptor, attributes, as: local)
        } else {
            await large.enter()
            do { try await downloadLarge(path, attributes, partial, to: local) } catch {
                await large.leave()
                throw error
            }
            await large.leave()
        }
        meter.finishFile()
    }

    private func downloadLarge(_ path: String, _ attributes: RemoteAttributes, _ partial: Partial, to local: URL) async throws {
        try Task.checkCancellation()
        let size = attributes.size ?? 0
        if isResuming { partial.removeOutdated() }
        let descriptor = try partial.open(attributes, keeping: isResuming)
        // 是按顺序写的，所以现有的长度就是已经下好的。
        var position = isResuming ? min(Glue.length(descriptor), size) : 0
        meter.skip(position)
        var handle: Data?
        var pending: [(id: UInt32, count: Int)] = []
        do {
            let opened = try await client.open(path, .read)
            handle = opened
            var asked = position
            while true {
                try Task.checkCancellation()
                while pending.count < Self.window, asked < size {
                    // 手上有没收完的就不能等空位：大家都占着位置等，就谁也走不动了。
                    if pending.isEmpty { await blocks.enter() } else if await !blocks.tryEnter() { break }
                    let count = Int(min(UInt64(Self.chunk), size - asked))
                    do { pending.append((try await client.startRead(opened, at: asked, count: count), count)) } catch {
                        await blocks.leave()
                        throw error
                    }
                    asked += UInt64(count)
                }
                guard let next = pending.first else { break }
                var data = try await client.finishRead(next.id)
                pending.removeFirst()
                await blocks.leave()
                let end = position + UInt64(next.count)
                while true {
                    guard let part = data, !part.isEmpty else { throw SFTPError.changed(tr("文件在下载途中变小了")) }
                    try Glue.write(descriptor, part, at: position)
                    position += UInt64(part.count)
                    meter.add(part.count)
                    if position >= end { break }
                    // 服务器给的可以比要的少，补齐这一块。
                    data = try await client.read(opened, at: position, count: Int(end - position))
                }
            }
            // /proc 里的文件自称 0 字节，正在写的日志会变长：继续读到真正的末尾。
            while let data = try await client.read(opened, at: position, count: Self.chunk), !data.isEmpty {
                try Task.checkCancellation()
                try Glue.write(descriptor, data, at: position)
                position += UInt64(data.count)
                meter.grow(Int64(data.count))
                meter.add(data.count)
            }
        } catch {
            await client.abandon(pending.map(\.id))
            await blocks.leave(pending.count)
            if let handle { await client.closeQuietly(handle) }
            close(descriptor)
            if position == 0 || size == 0 || !keepsPartial() { unlink(partial.path) }
            throw error
        }
        if let handle { await client.closeQuietly(handle) }
        try partial.finish(descriptor, attributes, as: local)
    }

    /// 取消之后，把留在本机的半截文件清掉。只认自己起的名字。
    static func removePartials(of path: String, isDirectory: Bool, at local: URL) {
        let files = FileManager.default
        if isDirectory {
            let all = files.enumerator(at: local, includingPropertiesForKeys: nil)
            while let url = all?.nextObject() as? URL { if Partial.isPartial(url.lastPathComponent) { unlink(url.path) } }
        } else {
            Partial(local, of: path, RemoteAttributes()).removeAll()
        }
    }

    // MARK: 上传

    private struct LocalFile: Sendable {
        var local: URL
        var info: Glue.Info
        var path: String
    }

    func upload(_ local: URL, to path: String) async throws {
        let info = try Glue.info(local)
        // 先在本机数清楚有多少，才能在动手之前知道服务器放不放得下。
        var levels: [[String]] = []
        var files: [LocalFile] = []
        if info.isDirectory { try survey(local, path, 0, &levels, &files) } else { files = [LocalFile(local: local, info: info, path: path)] }
        let total = files.reduce(Int64(0)) { $0 + $1.info.size }
        meter.grow(total)
        // 续传时先看服务器上已经有多少，只算还差的。
        let there = isResuming ? await client.stats(files.map(\.path)) : [:]
        let have = files.reduce(Int64(0)) { $0 + min($1.info.size, Int64(there[$1.path]?.size ?? 0)) }
        if let space = await client.space(at: RemotePath.parent(path)) {
            try Self.checkRoom(for: total - have, free: space.free, capacity: space.capacity)
        }

        // 一层一层建，外面的先有。
        for folders in levels { try await each(folders, limit: 32) { try await makeFolder($0) } }
        guard info.isDirectory else { return try await uploadFile(files[0], there[path]) }
        try await each(files, limit: Self.files) { file in try await skipped.allowing(file.path) { try await uploadFile(file, there[file.path]) } }
        try skipped.report()
    }

    private func survey(_ local: URL, _ path: String, _ depth: Int, _ levels: inout [[String]], _ files: inout [LocalFile]) throws {
        try Task.checkCancellation()
        if levels.count <= depth { levels.append([]) }
        levels[depth].append(path)
        for child in try FileManager.default.contentsOfDirectory(at: local, includingPropertiesForKeys: nil) where child.lastPathComponent != ".DS_Store" {
            guard let info = try? Glue.info(child) else { continue }
            let target = RemotePath.join(path, RemotePath.uploadName(child))
            if !info.isDirectory {
                files.append(LocalFile(local: child, info: info, path: target))
            } else if !info.isSymlink {
                try survey(child, target, depth + 1, &levels, &files)
            }
        }
    }

    /// 传完要给服务器留出余地：磁盘写满会让上面的服务一起停掉。
    /// 余地是 1 GB 或磁盘的 5%，取小的；10 MB 以内的小文件不为难用户，放得下就行。
    static func checkRoom(for size: Int64, free: Int64, capacity: Int64) throws {
        let reserve = size > 10 << 20 ? min(1 << 30, capacity / 20) : 0
        guard size > free - reserve else { return }
        let words = [size, free].map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        throw SFTPError.local(tr("服务器的磁盘放不下，没有上传。要传 {0}，只剩 {1}；写满磁盘会让服务器出故障。", words[0], words[1]))
    }

    private func makeFolder(_ path: String) async throws {
        do {
            try await client.makeDirectory(path)
        } catch {
            // 已经有同名文件夹就合并进去。
            guard let existing = try? await client.stat(path), existing.isDirectory else { throw error }
        }
    }

    /// `existing`：续传时，服务器上已经有的那份。
    private func uploadFile(_ file: LocalFile, _ existing: RemoteAttributes?) async throws {
        try Task.checkCancellation()
        var start: UInt64 = 0
        if let existing, let size = existing.size {
            if size == UInt64(file.info.size), file.info.matches(existing.modified) {
                meter.skip(size)
                meter.finishFile()
                return
            }
            if size > Self.small, size < UInt64(file.info.size), try await isPrefix(file, size) { start = size }
        }
        // 直接写目标文件而不是“临时文件加改名”，这样不会改掉它原来的属主、权限和硬链接。
        if file.info.size <= Self.small {
            // 读完就关，等网络的时候不占着文件。
            let data = try reading(file) { try Glue.read($0, count: Int(file.info.size), at: 0) }
            guard data.count == file.info.size else { throw SFTPError.changed(tr("文件在上传途中变小了")) }
            try await client.writeSmall(file.path, data, permissions: file.info.permissions, modified: file.info.modified)
            meter.add(data.count)
        } else {
            await large.enter()
            do { try await uploadLarge(file, from: start) } catch {
                await large.leave()
                throw error
            }
            await large.leave()
        }
        meter.finishFile()
    }

    private func reading<R>(_ file: LocalFile, _ work: (Int32) throws -> R) throws -> R {
        let descriptor = Glue.open(file.local.path, O_RDONLY, 0)
        guard descriptor >= 0 else { throw SFTPError.changed(Glue.localError(tr("读不了 {0}", file.local.lastPathComponent)).localizedDescription) }
        defer { close(descriptor) }
        return try work(descriptor)
    }

    /// 服务器上那半截是不是这个文件的开头。对一下头和尾，免得接在别的内容后面。
    private func isPrefix(_ file: LocalFile, _ size: UInt64) async throws -> Bool {
        let descriptor = Glue.open(file.local.path, O_RDONLY, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        let handle = try await client.open(file.path, .read)
        var isSame = true
        for offset in [0, size - UInt64(Self.chunk)] {
            let theirs = try? await client.read(handle, at: offset, count: Self.chunk)
            let ours = try? Glue.read(descriptor, count: Self.chunk, at: offset)
            if theirs == nil || theirs != ours { isSame = false }
        }
        await client.closeQuietly(handle)
        return isSame
    }

    private func uploadLarge(_ file: LocalFile, from start: UInt64) async throws {
        try Task.checkCancellation()
        let descriptor = Glue.open(file.local.path, O_RDONLY, 0)
        guard descriptor >= 0 else { throw SFTPError.changed(Glue.localError(tr("读不了 {0}", file.local.lastPathComponent)).localizedDescription) }
        defer { close(descriptor) }
        let size = UInt64(file.info.size)
        let handle = try await client.open(
            file.path, start > 0 ? .write : [.write, .create, .truncate], permissions: start > 0 ? nil : file.info.permissions)
        meter.skip(start)
        var pending: [(id: UInt32, count: Int)] = []
        do {
            var sent = start
            while true {
                try Task.checkCancellation()
                while pending.count < Self.window, sent < size {
                    if pending.isEmpty { await blocks.enter() } else if await !blocks.tryEnter() { break }
                    do {
                        let count = Int(min(UInt64(Self.chunk), size - sent))
                        let data = try Glue.read(descriptor, count: count, at: sent)
                        guard data.count == count else { throw SFTPError.changed(tr("文件在上传途中变小了")) }
                        // 按顺序发，服务器就按顺序写：断在哪里，前面的都是完整的。
                        pending.append((try await client.startWrite(handle, at: sent, data), count))
                        sent += UInt64(count)
                    } catch {
                        await blocks.leave()
                        throw error
                    }
                }
                guard let next = pending.first else { break }
                try await client.finishWrite(next.id)
                pending.removeFirst()
                await blocks.leave()
                meter.add(next.count)
            }
        } catch {
            await client.abandon(pending.map(\.id))
            await blocks.leave(pending.count)
            await client.closeQuietly(handle)
            throw error
        }
        try? await client.setModified(handle, file.info.modified)
        try await client.close(handle: handle)
    }

    /// 每一项都做，同时最多 `limit` 个。
    private func each<T: Sendable>(_ items: [T], limit: Int, _ work: @escaping @Sendable (T) async throws -> Void) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, item) in items.enumerated() {
                try Task.checkCancellation()
                if index >= limit { try await group.next() }
                group.addTask { try await work(item) }
            }
            try await group.waitForAll()
        }
    }
}

/// 文件夹里个别文件没权限、刚好被删，不该让其它几万个也停下来：记下来接着传，最后一起说。
private final class Skipped: Sendable {
    private let state = Locked((count: 0, inRow: 0, first: ""))

    func allowing(_ path: String, when isAllowed: Bool = true, _ work: () async throws -> Void) async throws {
        do {
            try await work()
            state.with { $0.inRow = 0 }
        } catch let error as SFTPError where isAllowed && error.isAboutOneFile {
            let tooMany = state.with { state in
                if state.count == 0 { state.first = "\(RemotePath.name(path))：\(error.localizedDescription)" }
                state.count += 1
                state.inRow += 1
                return state.inRow >= 50
            }
            // 一连几十个都不行，就不是个别文件的问题了，比如磁盘满了。
            if tooMany { throw error }
        }
    }

    func report() throws {
        let (count, _, first) = state.with { $0 }
        if count > 0 { throw SFTPError.local(tr("有 {0} 个没有传成。{1}", count, first)) }
    }
}

extension SFTPError {
    fileprivate var isAboutOneFile: Bool {
        switch self {
        case .denied, .notFound, .failed, .changed: true
        case .endOfFile, .local, .malformed, .disconnected: false
        }
    }
}

/// 下载时旁边的临时文件。名字由来源和版本决定，所以下次能认出来接着写；服务器上的文件变了，名字就对不上，不会接错。
private struct Partial {
    private let folder: URL
    private let prefix: String
    private let version: String

    init(_ local: URL, of path: String, _ attributes: RemoteAttributes) {
        folder = local.deletingLastPathComponent()
        // FNV-1a：每次运行结果都一样，标准库的哈希做不到。
        let hash = "\(path)\n\(local.lastPathComponent)".utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        prefix = ".swell-" + String(repeating: "0", count: hash.leadingZeroBitCount / 4) + (hash == 0 ? "" : String(hash, radix: 16)) + "-"
        version = "\(attributes.size ?? 0)-\(Int(attributes.modified?.timeIntervalSince1970 ?? 0))"
    }

    var path: String { folder.appendingPathComponent(prefix + version + ".swell").path }

    static func isPartial(_ name: String) -> Bool { name.hasPrefix(".swell-") && name.hasSuffix(".swell") }

    private func others() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(prefix) && Self.isPartial($0) }.map { folder.appendingPathComponent($0).path }
    }

    func removeAll() { for path in others() { unlink(path) } }
    func removeOutdated() { for path in others() where path != self.path { unlink(path) } }

    func open(_ attributes: RemoteAttributes, keeping: Bool) throws -> Int32 {
        let mode = mode_t((attributes.permissions ?? 0o644) & 0o777 | 0o600)
        let descriptor = Glue.open(path, O_WRONLY | O_CREAT | (keeping ? 0 : O_TRUNC), mode)
        guard descriptor >= 0 else { throw Glue.localError(tr("写不了 {0}", folder.path)) }
        return descriptor
    }

    /// 关上，写好修改时间，改成正式的名字。修改时间和服务器上一样，续传时才认得出它已经下好了。
    func finish(_ descriptor: Int32, _ attributes: RemoteAttributes, as local: URL) throws {
        if let modified = attributes.modified { Glue.setModified(descriptor, modified) }
        close(descriptor)
        guard rename(path, local.path) == 0 else {
            let error = Glue.localError(tr("无法保存为 {0}", local.lastPathComponent))
            unlink(path)
            throw error
        }
    }
}

/// 对几个系统调用的薄包装，避开和类型里同名方法的混淆。
enum Glue {
    struct Info: Sendable {
        var isDirectory: Bool
        var isSymlink: Bool
        var size: Int64
        var permissions: UInt32
        var modified: Date

        /// SFTP 第 3 版的时间只到秒。
        func matches(_ other: Date?) -> Bool { other.map { Int($0.timeIntervalSince1970) == Int(modified.timeIntervalSince1970) } ?? false }
    }

    static func open(_ path: String, _ flags: Int32, _ mode: mode_t) -> Int32 {
        #if canImport(Darwin)
        Darwin.open(path, flags | O_CLOEXEC, mode)
        #else
        Glibc.open(path, flags | O_CLOEXEC, mode)
        #endif
    }

    static func info(_ url: URL) throws -> Info {
        var link = stat()
        var target = stat()
        guard lstat(url.path, &link) == 0, stat(url.path, &target) == 0 else {
            throw localError(tr("读不了 {0}", url.lastPathComponent))
        }
        #if canImport(Darwin)
        let seconds = target.st_mtimespec.tv_sec
        #else
        let seconds = target.st_mtim.tv_sec
        #endif
        return Info(
            isDirectory: target.st_mode & S_IFMT == S_IFDIR, isSymlink: link.st_mode & S_IFMT == S_IFLNK,
            size: Int64(target.st_size), permissions: UInt32(target.st_mode & 0o777), modified: Date(timeIntervalSince1970: Double(seconds)))
    }

    static func length(_ descriptor: Int32) -> UInt64 { UInt64(max(lseek(descriptor, 0, SEEK_END), 0)) }

    static func setModified(_ descriptor: Int32, _ date: Date) {
        let time = timespec(tv_sec: .init(date.timeIntervalSince1970), tv_nsec: 0)
        _ = futimens(descriptor, [time, time])
    }

    static func write(_ descriptor: Int32, _ data: Data, at offset: UInt64) throws {
        try data.withUnsafeBytes { raw in
            var written = 0
            while written < raw.count {
                let count = pwrite(descriptor, raw.baseAddress! + written, raw.count - written, off_t(offset) + off_t(written))
                if count > 0 { written += count } else if errno != EINTR { throw localError(tr("写入本机文件失败")) }
            }
        }
    }

    static func read(_ descriptor: Int32, count: Int, at offset: UInt64) throws -> Data {
        var data = Data(count: count)
        let got = data.withUnsafeMutableBytes { raw in
            var total = 0
            while total < count {
                let step = pread(descriptor, raw.baseAddress! + total, count - total, off_t(offset) + off_t(total))
                if step > 0 { total += step } else if step == 0 || errno != EINTR { break }
            }
            return total
        }
        return data.prefix(got)
    }

    static func localError(_ text: String) -> SFTPError { .local("\(text)：\(String(cString: strerror(errno)))") }
}
