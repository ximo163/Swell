import Foundation

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

// MARK: - 结论

/// 占着端口的程序。
public struct PortHolder: Equatable, Sendable {
    public var name: String
    public var pid: Int32
    /// 完整命令。只在它是 ssh 时才有：别的程序的命令行里可能带着密码，不拿来显示。
    public var command: String?
}

/// 为什么没有转发。
public enum ForwardProblem: Equatable, Sendable {
    /// 这台服务器的另一条规则占着同一个端口。
    case otherRule(destination: String)
    /// Swell 里另一台服务器的规则占着。
    case otherServer(id: UUID, rule: UUID, title: String)
    /// 本机的另一个程序占着。
    case usedByProgram(PortHolder)
    /// 有程序占着，但它属于别的用户或系统，看不到名字。
    case usedByHidden
    /// 本机 1024 以下的端口。
    case needsAdmin
    /// 服务器上的端口被占着。
    case usedOnServer(program: String?)
    /// 服务器上 1024 以下的端口。
    case needsRoot
    /// 端口空着，是 sshd 不允许。
    case forbidden
    case other(String)

    /// 一句话的结论。
    public var title: String {
        switch self {
        case .otherRule: tr("和另一条规则用了同一个端口")
        case .otherServer(_, _, let title): tr("「{0}」正在转发这个端口", title)
        case .usedByProgram(let holder):
            holder.name == "ssh" ? tr("被 Swell 以外的一个 ssh 连接占用") : tr("被 {0} 占用", holder.name)
        case .usedByHidden: tr("被系统或其他用户的程序占用")
        case .needsAdmin: tr("1024 以下的端口要管理员权限")
        case .usedOnServer(let program):
            program.map { $0.hasPrefix("sshd") ? tr("服务器上已有另一个 ssh 连接在转发它") : tr("在服务器上被 {0} 占用", $0) }
                ?? tr("在服务器上已被占用")
        case .needsRoot: tr("服务器上 1024 以下的端口要用 root 登录")
        case .forbidden: tr("服务器不允许远程转发")
        case .other: tr("ssh 没能打开这个端口")
        }
    }

    /// 依据，以及可以怎么办。
    public func advice(for rule: Forward) -> String {
        switch self {
        case .otherRule(let destination):
            tr("这台服务器转发到 {0} 的规则已经在用 {1} 端口。给其中一条换个监听端口。", destination, rule.listenPort)
        case .otherServer:
            tr("同一个端口同一时间只能转发一份。那边断开或关掉后，这里会自动接上；也可以现在就改由这里转发。")
        case .usedByProgram(let holder): tr("进程号 {0}。退出它再重试，或者换一个监听端口。", holder.pid)
        case .usedByHidden: tr("没有权限看到是哪个程序。在本机终端运行下面这句可以查出来：")
        case .needsAdmin, .needsRoot: tr("换一个 1024 以上的监听端口，例如 {0}。", rule.listenPort + 8000)
        case .usedOnServer(let program):
            program?.hasPrefix("sshd") == true
                ? tr("如果刚断过线，可能是旧连接还没被服务器清掉，过一会儿再重试。")
                : tr("在服务器上停掉占用它的程序，或者换一个监听端口。")
        case .forbidden: tr("端口没有被占用，是 sshd 的设置拒绝了。请管理员检查 AllowTcpForwarding 和 PermitListen。")
        case .other(let text): text
        }
    }

    /// 一句命令：要么是拿去查原因的，要么是占着端口的那个 ssh 自己的。
    public func command(for rule: Forward) -> String? {
        switch self {
        case .usedByHidden: "sudo lsof -nP -iTCP:\(rule.listenPort) -sTCP:LISTEN"
        case .usedByProgram(let holder): holder.command
        default: nil
        }
    }
}

/// 端口开着，但有问题。
public enum ForwardWarning: Equatable, Sendable {
    public enum Trouble: Equatable, Sendable {
        case refused, silent, unknownHost
        case other(String)
    }

    case target(Trouble, address: String, fromServer: Bool)
    /// sshd 不许从它那里往外连。
    case forbidden
    /// 还有别的程序在听同一个端口（另一个地址上）。
    case shared(PortHolder, port: Int)

    public var title: String {
        switch self {
        case .target(_, let address, let fromServer):
            fromServer ? tr("端口开了，但服务器连不上 {0}", address) : tr("端口开了，但这台 Mac 连不上 {0}", address)
        case .forbidden: tr("端口开了，但服务器不放行")
        case .shared(let holder, _): tr("端口开了，但 {0} 也在用它", holder.name)
        }
    }

    public var advice: String {
        switch self {
        case .target(.refused, _, _): tr("对方拒绝连接，多半是那边的程序没有启动，或者端口写错了。")
        case .target(.silent, _, _): tr("对方没有回应。请检查地址，或是否被防火墙拦住。")
        case .target(.unknownHost, _, _): tr("找不到这个名字，请检查目标地址有没有写错。")
        case .target(.other(let text), _, _): text
        case .forbidden: tr("sshd 的设置禁止了转发。请管理员检查 AllowTcpForwarding 和 PermitOpen。")
        case .shared(let holder, _):
            tr("连 127.0.0.1 会走转发，连 localhost 可能会走到 {0}（进程号 {1}）。", holder.name, holder.pid)
        }
    }
}

// MARK: - 本机端口

enum LocalPorts {
    /// 谁在本机听这个端口。只看得到当前用户自己的程序。
    static func holders(of port: Int) async -> [PortHolder] {
        let script = #"""
            for p in $(lsof -nP -t -iTCP:"$1" -sTCP:LISTEN 2>/dev/null | head -n 5); do
            echo "$p|$(ps -p "$p" -o comm=)|$(ps -p "$p" -o args=)"
            done
            """#
        let command = LaunchCommand(
            path: "/bin/sh", arguments: ["-c", script, "sh", String(port)],
            environment: ["PATH": "/usr/sbin:/usr/bin:/sbin:/bin", "LANG": "en_US.UTF-8"])
        guard let result = try? await command.run(timeout: 8) else { return [] }
        return parse(result.output)
    }

    static func parse(_ output: String) -> [PortHolder] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
            // macOS 给的是完整路径，Linux 只给名字。
            guard parts.count == 3, let pid = Int32(parts[0]), let name = parts[1].split(separator: "/").last else { return nil }
            let program = String(name).trimmed
            return PortHolder(name: program, pid: pid, command: program == "ssh" ? String(parts[2]).trimmed : nil)
        }
    }
}

// MARK: - 服务器上的端口

enum RemotePorts {
    /// 列出服务器上正在听的端口。Linux 用 ss，没有就用 netstat；最后一种写法给 macOS。
    static let command =
        "exec sh -c 'PATH=$PATH:/usr/sbin:/sbin; ss -ltnp 2>/dev/null || netstat -ltnp 2>/dev/null || netstat -an -p tcp'"

    struct Holder: Equatable {
        /// 不是 root 时，只看得到自己的程序。
        var name: String?
    }

    static func holder(of port: Int, in listing: String) -> Holder? {
        var found: Holder?
        for line in listing.split(whereSeparator: \.isNewline) where line.contains("LISTEN") {
            let words = line.split(whereSeparator: \.isWhitespace)
            guard words.contains(where: { $0.hasSuffix(":\(port)") || $0.hasSuffix(".\(port)") }) else { continue }
            let name = line.firstMatch(of: /\(\("([^"]+)",pid=/).map { String($0.1) }
                ?? line.firstMatch(of: /\s\d+\/([^\s:]+)/).map { String($0.1) }
            if let name { return Holder(name: name) }
            found = Holder(name: nil)
        }
        return found
    }
}

// MARK: - 目标通不通

enum TargetCheck {
    enum Result: Equatable {
        case reached, forbidden
        case trouble(ForwardWarning.Trouble)
    }

    /// 经主连接从服务器那边连一次目标，连上就断开，不发任何数据。
    @MainActor
    static func fromServer(_ address: String, _ plan: SSHPlan, _ master: PipedProcess) async -> Result {
        let mark = master.errorMark
        guard let result = try? await plan.reach(address).run(timeout: 6) else { return .reached }
        // 有的程序在我们断开后仍不收线，这时靠 ssh 自己的记录判断已经连上了。
        if result.status == 0 || !result.output.isEmpty || result.errors.contains("master session id") { return .reached }
        try? await Task.sleep(for: .milliseconds(80))
        let said = master.errorText(since: mark)
        if said.contains("administratively prohibited") { return .forbidden }
        // 原因写在主进程里：channel 3: open failed: connect failed: Connection refused
        guard let line = said.split(whereSeparator: \.isNewline).last(where: { $0.contains("open failed") }) else {
            return .trouble(.silent)
        }
        return .trouble(trouble(String(line.split(separator: ":").last ?? line).trimmed))
    }

    /// 从这台 Mac 连一次目标。能连上时返回 nil。
    static func fromHere(_ host: String, _ port: Int, seconds: Int32 = 4) async -> ForwardWarning.Trouble? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: dial(host, port, seconds)) }
        }
    }

    private static func dial(_ host: String, _ port: Int, _ seconds: Int32) -> ForwardWarning.Trouble? {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = streamSocket
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &list) == 0 else { return .unknownHost }
        defer { freeaddrinfo(list) }
        var last = ForwardWarning.Trouble.silent
        var next = list
        while let info = next {
            next = info.pointee.ai_next
            let descriptor = socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
            guard descriptor >= 0 else { continue }
            defer { close(descriptor) }
            _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
            if connect(descriptor, info.pointee.ai_addr, info.pointee.ai_addrlen) == 0 { return nil }
            var code = errno
            if code == EINPROGRESS {
                var waiting = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                guard poll(&waiting, 1, seconds * 1000) > 0 else { continue }
                var size = socklen_t(MemoryLayout<Int32>.size)
                getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &code, &size)
                if code == 0 { return nil }
            }
            last = trouble(String(cString: strerror(code)))
        }
        return last
    }

    static func trouble(_ text: String) -> ForwardWarning.Trouble {
        let lower = text.lowercased()
        if lower.contains("refused") { return .refused }
        if ["timed out", "no route", "unreachable"].contains(where: { lower.contains($0) }) { return .silent }
        if ["not known", "name resolution", "nodename", "no address", "unknown host"].contains(where: { lower.contains($0) }) { return .unknownHost }
        return .other(text)
    }
}
