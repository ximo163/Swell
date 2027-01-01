import Foundation

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// 经 SOCKS5 或 HTTP 代理连到服务器，然后在标准输入输出和套接字之间搬数据。
/// 系统自带的 nc 不支持带用户名密码的代理，所以自己做。只在 swell-helper 里运行，全程阻塞。
struct ProxyTunnel {
    var kind: Route.Kind
    var proxyHost: String
    var proxyPort: Int
    var user: String
    var password: String

    func run(host: String, port: Int) throws {
        let descriptor = try dial()
        defer { close(descriptor) }
        // 握手阶段限时，之后的数据传输不限。
        setTimeout(descriptor, seconds: 20)
        switch kind {
        case .socks5: try socks5(descriptor, host: host, port: port)
        case .http: try httpConnect(descriptor, host: host, port: port)
        case .direct, .jump: throw SocketError("不支持的代理类型")
        }
        setTimeout(descriptor, seconds: 0)
        // 有数据就发，不攒着。攒着的话，每个小请求都要多等一个来回，敲字和翻文件夹都会变慢。
        var on: Int32 = 1
        setsockopt(descriptor, Int32(IPPROTO_TCP), TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))
        relay(descriptor)
    }

    private func dial() throws -> Int32 {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = streamSocket
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(proxyHost, String(proxyPort), &hints, &list) == 0 else {
            throw SocketError("找不到代理服务器 {0}", proxyHost)
        }
        defer { freeaddrinfo(list) }
        var next = list
        while let info = next {
            let descriptor = socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
            if descriptor >= 0 {
                if connect(descriptor, info.pointee.ai_addr, info.pointee.ai_addrlen) == 0 { return descriptor }
                close(descriptor)
            }
            next = info.pointee.ai_next
        }
        throw SocketError("连不上代理 {0}:{1}，请检查它是否在运行", proxyHost, proxyPort)
    }

    private func setTimeout(_ descriptor: Int32, seconds: Int) {
        var value = timeval()
        value.tv_sec = .init(seconds)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &value, socklen_t(MemoryLayout<timeval>.size))
    }

    private func receive(_ descriptor: Int32, _ count: Int) throws -> [UInt8] {
        var result = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: count)
        while result.count < count {
            let got = read(descriptor, &buffer, count - result.count)
            if got > 0 {
                result += buffer[0..<got]
            } else if got < 0, errno == EINTR {
                continue
            } else {
                throw SocketError("代理没有按预期回应，请检查代理类型和端口")
            }
        }
        return result
    }

    // MARK: SOCKS5（RFC 1928 / 1929）

    private func socks5(_ descriptor: Int32, host: String, port: Int) throws {
        let methods: [UInt8] = user.isEmpty ? [0] : [0, 2]
        _ = writeAll(descriptor, Data([5, UInt8(methods.count)] + methods))
        let choice = try receive(descriptor, 2)
        guard choice[0] == 5 else { throw SocketError("对方不是 SOCKS5 代理") }
        switch choice[1] {
        case 0: break
        case 2:
            let name = Array(user.utf8.prefix(255))
            let secret = Array(password.utf8.prefix(255))
            _ = writeAll(descriptor, Data([1, UInt8(name.count)] + name + [UInt8(secret.count)] + secret))
            guard try receive(descriptor, 2)[1] == 0 else { throw SocketError("代理的用户名或密码不对") }
        default: throw SocketError("代理需要用户名和密码")
        }

        // 域名交给代理去解析，这样只有代理能看到的内网名字也能用。
        let name = Array(host.utf8)
        guard name.count <= 255 else { throw SocketError("服务器地址太长") }
        _ = writeAll(
            descriptor, Data([5, 1, 0, 3, UInt8(name.count)] + name + [UInt8(port >> 8 & 0xFF), UInt8(port & 0xFF)]))
        let head = try receive(descriptor, 4)
        guard head[1] == 0 else { throw SocketError("代理连不上服务器：{0}", Self.socksReason(head[1])) }
        switch head[3] {
        case 1: _ = try receive(descriptor, 4 + 2)
        case 4: _ = try receive(descriptor, 16 + 2)
        case 3: _ = try receive(descriptor, Int(try receive(descriptor, 1)[0]) + 2)
        default: throw SocketError("代理的回应看不懂")
        }
    }

    /// 返回原文，和其它参数一起由 App 翻译。
    private static func socksReason(_ code: UInt8) -> String {
        switch code {
        case 2: "代理的规则不允许"
        case 3: "网络不可达"
        case 4: "主机不可达"
        case 5: "端口拒绝连接"
        case 6: "超时"
        default: "SOCKS \(code)"
        }
    }

    // MARK: HTTP CONNECT

    private func httpConnect(_ descriptor: Int32, host: String, port: Int) throws {
        let target = host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
        var request = "CONNECT \(target) HTTP/1.1\r\nHost: \(target)\r\n"
        if !user.isEmpty {
            request += "Proxy-Authorization: Basic \(Data("\(user):\(password)".utf8).base64EncodedString())\r\n"
        }
        _ = writeAll(descriptor, Data((request + "\r\n").utf8))

        // 逐字节读到空行：后面紧跟着的就是 SSH 数据，不能多读。
        var head = [UInt8]()
        while !head.suffix(4).elementsEqual([13, 10, 13, 10]) {
            guard head.count < 16 * 1024 else { throw SocketError("代理的回应看不懂") }
            head += try receive(descriptor, 1)
        }
        let status = String(decoding: head, as: UTF8.self).split(separator: "\r\n").first ?? ""
        let words = status.split(separator: " ")
        guard words.count >= 2, words[0].hasPrefix("HTTP/") else { throw SocketError("对方不是 HTTP 代理") }
        switch words[1] {
        case let code where code.hasPrefix("2"): return
        case "407": throw SocketError("代理的用户名或密码不对")
        default: throw SocketError("代理连不上服务器：{0}", status)
        }
    }

    // MARK: 搬数据

    private func relay(_ descriptor: Int32) {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var inputOpen = true
        while true {
            var set = [
                pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0),
                pollfd(fd: inputOpen ? STDIN_FILENO : -1, events: Int16(POLLIN), revents: 0),
            ]
            guard poll(&set, 2, -1) >= 0 else {
                if errno == EINTR { continue }
                return
            }
            if set[0].revents != 0 {
                let count = read(descriptor, &buffer, buffer.count)
                guard count > 0, writeAll(STDOUT_FILENO, Data(buffer[0..<count])) else { return }
            }
            if set[1].revents != 0 {
                let count = read(STDIN_FILENO, &buffer, buffer.count)
                if count > 0 {
                    guard writeAll(descriptor, Data(buffer[0..<count])) else { return }
                } else {
                    inputOpen = false
                    shutdown(descriptor, Int32(SHUT_WR))
                }
            }
        }
    }
}
