import Foundation

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// 传输的字节计数，传输线程写、界面定时读。
final class ProgressMeter: Sendable {
    private let counts = Locked((done: Int64(0), total: Int64(0)))
    func add(_ bytes: Int) { counts.with { $0.done += Int64(bytes) } }
    func grow(_ bytes: Int64) { counts.with { $0.total += bytes } }
    var value: (done: Int64, total: Int64) { counts.with { $0 } }
}

/// 一个文件或一整个文件夹的上传下载。
/// 同时在途 64 个 32 KB 的请求：网络来回再慢，速度也不受单个请求拖累。
struct FileCopier {
    let client: SFTPClient
    let meter: ProgressMeter

    private static let chunk = 32 * 1024
    private static let window = 64

    // MARK: 下载

    /// 先写到旁边的临时文件，完整了再改名，不会留下看似完整的半截文件。
    func download(_ entry: RemoteEntry, to local: URL) async throws {
        if entry.isDirectory {
            try await downloadFolder(entry.path, to: local)
        } else {
            let attributes = entry.attributes.isSymlink ? try await client.stat(entry.path) : entry.attributes
            meter.grow(Int64(attributes.size ?? 0))
            try await downloadFile(entry.path, attributes, to: local)
        }
    }

    private func downloadFolder(_ path: String, to local: URL) async throws {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        var folders: [RemoteEntry] = []
        var files: [(RemoteEntry, RemoteAttributes)] = []
        for entry in try await client.list(path) {
            if entry.isDirectory {
                // 不跟进指向文件夹的链接，它可能绕回上级。
                if !entry.attributes.isSymlink { folders.append(entry) }
            } else if entry.attributes.isSymlink {
                // 断掉的链接没有内容可下。
                if let target = try? await client.stat(entry.path), target.isRegularFile { files.append((entry, target)) }
            } else if entry.attributes.isRegularFile {
                files.append((entry, entry.attributes))
            }
        }
        meter.grow(files.reduce(0) { $0 + Int64($1.1.size ?? 0) })
        for (entry, attributes) in files {
            try await downloadFile(entry.path, attributes, to: local.appendingPathComponent(entry.name))
        }
        for folder in folders { try await downloadFolder(folder.path, to: local.appendingPathComponent(folder.name)) }
    }

    private func downloadFile(_ path: String, _ attributes: RemoteAttributes, to local: URL) async throws {
        let handle = try await client.open(path, .read)
        let partial = local.deletingLastPathComponent()
            .appendingPathComponent(".\(local.lastPathComponent).\(UUID().uuidString.prefix(8)).swell")
        let mode = mode_t((attributes.permissions ?? 0o644) & 0o777 | 0o600)
        let descriptor = Glue.open(partial.path, O_WRONLY | O_CREAT | O_EXCL, mode)
        guard descriptor >= 0 else {
            try? await client.close(handle: handle)
            throw Glue.localError(tr("写不了 {0}", local.deletingLastPathComponent().path))
        }
        do {
            let size = attributes.size ?? 0
            try await inWindow(size: size) { offset, count in
                var position = offset
                let end = offset + UInt64(count)
                while position < end {
                    guard let data = try await client.read(handle, at: position, count: Int(end - position)), !data.isEmpty
                    else { throw SFTPError.local(tr("文件在下载途中变小了")) }
                    try Glue.write(descriptor, data, at: position)
                    position += UInt64(data.count)
                    meter.add(data.count)
                }
            }
            // /proc 里的文件自称 0 字节，正在写的日志会变长：继续读到真正的末尾。
            var position = size
            while let data = try await client.read(handle, at: position, count: Self.chunk), !data.isEmpty {
                try Task.checkCancellation()
                try Glue.write(descriptor, data, at: position)
                position += UInt64(data.count)
                meter.grow(Int64(data.count))
                meter.add(data.count)
            }
            close(descriptor)
            try? await client.close(handle: handle)
            guard rename(partial.path, local.path) == 0 else { throw Glue.localError(tr("无法保存为 {0}", local.lastPathComponent)) }
        } catch {
            close(descriptor)
            unlink(partial.path)
            try? await client.close(handle: handle)
            throw error
        }
    }

    // MARK: 上传

    func upload(_ local: URL, to path: String) async throws {
        let info = try Glue.info(local)
        if info.isDirectory {
            try await uploadFolder(local, to: path)
        } else {
            meter.grow(info.size)
            try await uploadFile(local, info, to: path)
        }
    }

    private func uploadFolder(_ local: URL, to path: String) async throws {
        try Task.checkCancellation()
        do {
            try await client.makeDirectory(path)
        } catch {
            // 已经有同名文件夹就合并进去。
            guard let existing = try? await client.stat(path), existing.isDirectory else { throw error }
        }
        var folders: [URL] = []
        var files: [(URL, Glue.Info)] = []
        let children = try FileManager.default.contentsOfDirectory(at: local, includingPropertiesForKeys: nil)
        for child in children where child.lastPathComponent != ".DS_Store" {
            guard let info = try? Glue.info(child) else { continue }
            if info.isDirectory {
                if !info.isSymlink { folders.append(child) }
            } else {
                files.append((child, info))
            }
        }
        meter.grow(files.reduce(0) { $0 + $1.1.size })
        for (file, info) in files {
            try await uploadFile(file, info, to: RemotePath.join(path, RemotePath.uploadName(file)))
        }
        for folder in folders { try await uploadFolder(folder, to: RemotePath.join(path, RemotePath.uploadName(folder))) }
    }

    private func uploadFile(_ local: URL, _ info: Glue.Info, to path: String) async throws {
        let descriptor = Glue.open(local.path, O_RDONLY, 0)
        guard descriptor >= 0 else { throw Glue.localError(tr("读不了 {0}", local.lastPathComponent)) }
        defer { close(descriptor) }
        // 直接写目标文件而不是“临时文件加改名”，这样不会改掉它原来的属主、权限和硬链接。
        let handle = try await client.open(path, [.write, .create, .truncate], permissions: info.permissions)
        do {
            try await inWindow(size: UInt64(info.size)) { offset, count in
                let data = try Glue.read(descriptor, count: count, at: offset)
                guard data.count == count else { throw SFTPError.local(tr("文件在上传途中变小了")) }
                try await client.write(handle, at: offset, data)
                meter.add(count)
            }
        } catch {
            try? await client.close(handle: handle)
            throw error
        }
        try await client.close(handle: handle)
    }

    /// 把 0..<size 切块，最多同时处理 `window` 块。
    private func inWindow(size: UInt64, _ body: @escaping @Sendable (UInt64, Int) async throws -> Void) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            var offset: UInt64 = 0
            var running = 0
            while offset < size {
                try Task.checkCancellation()
                if running == Self.window {
                    _ = try await group.next()
                    running -= 1
                }
                let start = offset
                let count = Int(min(UInt64(Self.chunk), size - offset))
                group.addTask { try await body(start, count) }
                offset += UInt64(count)
                running += 1
            }
            try await group.waitForAll()
        }
    }
}

/// 对几个系统调用的薄包装，避开和类型里同名方法的混淆。
private enum Glue {
    struct Info {
        var isDirectory: Bool
        var isSymlink: Bool
        var size: Int64
        var permissions: UInt32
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
        return Info(
            isDirectory: target.st_mode & S_IFMT == S_IFDIR, isSymlink: link.st_mode & S_IFMT == S_IFLNK,
            size: Int64(target.st_size), permissions: UInt32(target.st_mode & 0o777))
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
