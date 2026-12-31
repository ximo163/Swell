import Foundation

/// swell-helper 的全部逻辑。两种用法：
/// - `swell-helper <提问>`：ssh 通过 SSH_ASKPASS 调用，把回答打到标准输出；
/// - `swell-helper proxy <类型> <代理地址> <代理端口> open|login <目标地址> <目标端口>`：作为 ProxyCommand 运行。
public enum HelperMain {
    public static func run(_ arguments: [String]) -> Int32 {
        signal(SIGPIPE, SIG_IGN)
        do {
            if arguments.first == "proxy", arguments.count == 7 {
                try proxy(Array(arguments.dropFirst()))
            } else {
                let reply = try ask(.ssh, prompt: arguments.joined(separator: " "))
                guard reply.ok else { return 1 }
                print(reply.value)
            }
            return 0
        } catch {
            let known = error as? SocketError ?? SocketError(error.localizedDescription)
            FileHandle.standardError.write(Data((known.line + "\n").utf8))
            return 1
        }
    }

    private static func proxy(_ words: [String]) throws {
        guard let kind = Route.Kind(rawValue: words[0]), let proxyPort = Int(words[2]), let port = Int(words[5]) else {
            throw SocketError("代理参数不对")
        }
        var tunnel = ProxyTunnel(kind: kind, proxyHost: words[1], proxyPort: proxyPort, user: "", password: "")
        if words[3] == "login" {
            let reply = try ask(.proxy, prompt: "")
            guard reply.ok else { throw SocketError("没有拿到代理的用户名和密码") }
            tunnel.user = reply.user
            tunnel.password = reply.value
        }
        try tunnel.run(host: words[4], port: port)
    }

    private static func ask(_ kind: AskRequest.Kind, prompt: String) throws -> AskReply {
        let variables = ProcessInfo.processInfo.environment
        guard let path = variables["SWELL_ASK_SOCK"], let token = variables["SWELL_ASK_TOKEN"] else {
            throw SocketError("这个程序由 Swell 调用，不能单独运行")
        }
        let request = AskRequest(token: token, hop: variables["SWELL_HOP"] ?? "", kind: kind, prompt: prompt)
        return try JSONDecoder().decode(AskReply.self, from: LineServer.ask(path: path, JSONEncoder().encode(request)))
    }
}
