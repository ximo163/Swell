import Foundation

/// SFTP 第 3 版（draft-ietf-secsh-filexfer-02）的编解码，只含用到的部分。OpenSSH 服务端就是这一版。
enum SFTPType {
    static let initialize: UInt8 = 1
    static let version: UInt8 = 2
    static let open: UInt8 = 3
    static let close: UInt8 = 4
    static let read: UInt8 = 5
    static let write: UInt8 = 6
    static let lstat: UInt8 = 7
    static let fsetstat: UInt8 = 10
    static let opendir: UInt8 = 11
    static let readdir: UInt8 = 12
    static let remove: UInt8 = 13
    static let mkdir: UInt8 = 14
    static let rmdir: UInt8 = 15
    static let realpath: UInt8 = 16
    static let stat: UInt8 = 17
    static let rename: UInt8 = 18
    static let status: UInt8 = 101
    static let handle: UInt8 = 102
    static let data: UInt8 = 103
    static let name: UInt8 = 104
    static let attributes: UInt8 = 105
    static let extended: UInt8 = 200
    static let extendedReply: UInt8 = 201
}

struct SFTPOpenFlags: OptionSet {
    let rawValue: UInt32
    static let read = SFTPOpenFlags(rawValue: 0x01)
    static let write = SFTPOpenFlags(rawValue: 0x02)
    static let create = SFTPOpenFlags(rawValue: 0x08)
    static let truncate = SFTPOpenFlags(rawValue: 0x10)
}

public struct RemoteAttributes: Equatable, Sendable {
    public var size: UInt64?
    public var permissions: UInt32?
    public var modified: Date?

    private func hasType(_ type: UInt32) -> Bool { permissions.map { $0 & 0o170000 == type } ?? false }
    public var isDirectory: Bool { hasType(0o040000) }
    public var isSymlink: Bool { hasType(0o120000) }
    public var isRegularFile: Bool { hasType(0o100000) }
}

struct SFTPWriter {
    private(set) var data = Data()

    mutating func byte(_ value: UInt8) { data.append(value) }
    mutating func uint32(_ value: UInt32) { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
    mutating func uint64(_ value: UInt64) { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
    mutating func bytes(_ value: Data) {
        uint32(UInt32(value.count))
        data.append(value)
    }
    mutating func string(_ value: String) { bytes(Data(value.utf8)) }
    /// 只带权限的属性；nil 表示不带任何属性。
    mutating func attributes(permissions: UInt32?) {
        uint32(permissions == nil ? 0 : 0x04)
        if let permissions { uint32(permissions) }
    }
    /// 只带时间的属性。访问时间和修改时间必须一起给。
    mutating func times(_ modified: Date) {
        uint32(0x08)
        for _ in 0..<2 { uint32(UInt32(clamping: Int(modified.timeIntervalSince1970))) }
    }
}

struct SFTPReader {
    private let data: Data
    private var offset: Data.Index

    init(_ data: Data) {
        self.data = data
        offset = data.startIndex
    }

    var remaining: Int { data.endIndex - offset }

    private mutating func take(_ count: Int) throws -> Data {
        guard count >= 0, remaining >= count else { throw SFTPError.malformed }
        defer { offset += count }
        return data[offset..<offset + count]
    }

    mutating func byte() throws -> UInt8 { try take(1).first! }
    mutating func uint32() throws -> UInt32 { try take(4).reduce(0) { $0 << 8 | UInt32($1) } }
    mutating func uint64() throws -> UInt64 { try take(8).reduce(0) { $0 << 8 | UInt64($1) } }
    mutating func bytes() throws -> Data { try take(Int(uint32())) }
    mutating func string() throws -> String { String(decoding: try bytes(), as: UTF8.self) }

    mutating func attributes() throws -> RemoteAttributes {
        let flags = try uint32()
        var result = RemoteAttributes()
        if flags & 0x01 != 0 { result.size = try uint64() }
        if flags & 0x02 != 0 { _ = (try uint32(), try uint32()) }
        if flags & 0x04 != 0 { result.permissions = try uint32() }
        if flags & 0x08 != 0 {
            _ = try uint32()
            result.modified = Date(timeIntervalSince1970: Double(try uint32()))
        }
        if flags & 0x8000_0000 != 0 {
            for _ in 0..<(try uint32()) { _ = (try bytes(), try bytes()) }
        }
        return result
    }
}

public enum SFTPError: LocalizedError, Equatable, Sendable {
    case endOfFile
    case notFound
    case denied
    case failed(String)
    /// 问题出在本机这边，文字已经是给用户看的。
    case local(String)
    /// 传的途中文件被别人改了。
    case changed(String)
    case malformed
    case disconnected(String)

    init(code: UInt32, message: String) {
        switch code {
        case 1: self = .endOfFile
        case 2: self = .notFound
        case 3: self = .denied
        default: self = .failed(message)
        }
    }

    public var errorDescription: String? {
        switch self {
        case .endOfFile: tr("文件提前结束了")
        case .notFound: tr("文件或文件夹不存在")
        case .denied: tr("没有权限")
        case .failed(let text) where text.isEmpty || text == "Failure": tr("服务器拒绝了这个操作")
        case .failed(let text): tr("服务器说：{0}", text)
        case .local(let text), .changed(let text): text
        case .malformed: tr("服务器的回应看不懂")
        case .disconnected(let text): text.isEmpty ? tr("文件通道断开了") : text
        }
    }
}
