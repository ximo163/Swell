import Foundation

#if canImport(Darwin)
import Darwin
let streamSocket = SOCK_STREAM
#else
import Glibc
let streamSocket = Int32(SOCK_STREAM.rawValue)
#endif

/// 套接字和代理的错误。辅助程序不知道用户选了哪种语言，所以带着原文和参数，由 App 来翻译。
struct SocketError: LocalizedError, Codable, Equatable {
    let key: String
    let arguments: [String]

    init(_ key: String, _ arguments: CustomStringConvertible...) {
        self.key = key
        self.arguments = arguments.map(\.description)
    }

    var errorDescription: String? { tr(key, arguments: arguments.map { tr($0) }) }

    static let marker = "swell: "
    /// 写到标准错误的一行。
    var line: String { Self.marker + String(decoding: (try? JSONEncoder().encode(self)) ?? Data(), as: UTF8.self) }

    init?(line: String) {
        guard line.hasPrefix(Self.marker),
            let error = try? JSONDecoder().decode(Self.self, from: Data(line.dropFirst(Self.marker.count).utf8))
        else { return nil }
        self = error
    }
}

private func withUnixAddress<R>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> R) throws -> R {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
        throw SocketError("套接字路径太长：{0}", path)
    }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    return withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
}

/// 读到换行为止（不含换行）。太长或读不到完整一行时返回 nil。
func readLine(from descriptor: Int32, limit: Int = 64 * 1024) -> Data? {
    var line = Data()
    var byte: UInt8 = 0
    while line.count < limit {
        let count = read(descriptor, &byte, 1)
        if count == 1 {
            if byte == 0x0A { return line }
            line.append(byte)
        } else if count < 0, errno == EINTR {
            continue
        } else {
            return nil
        }
    }
    return nil
}

/// 本机套接字上的一问一答：每个连接发一行、收一行。
final class LineServer: @unchecked Sendable {
    private let descriptor: Int32
    private let path: String
    private let source: DispatchSourceRead

    init(path: String, handler: @escaping @Sendable (Data) async -> Data) throws {
        self.path = path
        let descriptor = socket(AF_UNIX, streamSocket, 0)
        guard descriptor >= 0 else { throw SocketError("无法创建套接字") }
        let bound = try withUnixAddress(path) { bind(descriptor, $0, $1) }
        guard bound == 0, chmod(path, 0o600) == 0, listen(descriptor, 16) == 0 else {
            close(descriptor)
            throw SocketError("无法监听 {0}", path)
        }
        self.descriptor = descriptor
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .global())
        source.setEventHandler {
            let client = accept(descriptor, nil, nil)
            guard client >= 0 else { return }
            DispatchQueue.global().async {
                guard let line = readLine(from: client) else {
                    close(client)
                    return
                }
                Task {
                    var reply = await handler(line)
                    reply.append(0x0A)
                    _ = writeAll(client, reply)
                    close(client)
                }
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    func stop() {
        source.cancel()
        unlink(path)
    }

    /// 发一行并等回答。会阻塞，只给辅助程序用。
    static func ask(path: String, _ message: Data) throws -> Data {
        let descriptor = socket(AF_UNIX, streamSocket, 0)
        guard descriptor >= 0 else { throw SocketError("无法创建套接字") }
        defer { close(descriptor) }
        guard try withUnixAddress(path, { connect(descriptor, $0, $1) }) == 0 else {
            throw SocketError("Swell 没有在运行")
        }
        guard writeAll(descriptor, message + [0x0A]), let line = readLine(from: descriptor) else {
            throw SocketError("Swell 没有回答")
        }
        return line
    }
}
