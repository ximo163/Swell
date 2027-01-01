import Foundation

/// 一台服务器的全部配置。整份配置加密后才落盘，见 `Vault`。
public struct Server: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// 域名、IP，或 ~/.ssh/config 里的别名。
    public var address: String
    /// 留空时交给 ssh 决定（~/.ssh/config 或 22）。
    public var port: Int?
    /// 留空时交给 ssh 决定（~/.ssh/config 或本机用户名）。
    public var user: String
    public var login: Login
    public var route: Route
    public var forwards: [Forward]
    /// 没选过颜色时为 nil，见 `water`。
    public var tint: Tint?
    /// 放在哪个文件夹里；nil 是最外层。
    public var folderID: UUID?

    public init(
        id: UUID = UUID(), name: String = "", address: String = "", port: Int? = nil, user: String = "",
        login: Login = Login(), route: Route = Route(), forwards: [Forward] = [], tint: Tint? = nil, folderID: UUID? = nil
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.port = port
        self.user = user
        self.login = login
        self.route = route
        self.forwards = forwards
        self.tint = tint
        self.folderID = folderID
    }

    public var title: String { name.isEmpty ? address : name }

    public var subtitle: String {
        var text = user.isEmpty ? address : "\(user)@\(address)"
        if let port, port != 22 { text += ":\(port)" }
        return text
    }
}

/// 侧栏里的文件夹，可以一层套一层。
public struct Folder: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// 上一层；nil 是最外层。
    public var parentID: UUID?
    public var isCollapsed: Bool?

    public init(id: UUID = UUID(), name: String, parentID: UUID? = nil) {
        self.id = id
        self.name = name
        self.parentID = parentID
    }
}

public struct Login: Codable, Hashable, Sendable {
    public enum Method: String, Codable, CaseIterable, Sendable {
        /// 按 ssh 的默认顺序：ssh-agent、~/.ssh 下的默认密钥、最后问密码。
        case automatic
        case password
        case key
    }

    public var method: Method
    public var password: String
    public var keyPath: String
    public var passphrase: String

    public init(method: Method = .automatic, password: String = "", keyPath: String = "", passphrase: String = "") {
        self.method = method
        self.password = password
        self.keyPath = keyPath
        self.passphrase = passphrase
    }

    /// `~/.ssh` 里现成的密钥，按 ssh 常用的几个名字找；一个都没有时为 nil。
    public static func defaultKeyPath(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        ["id_ed25519", "id_ecdsa", "id_rsa", "id_ed25519_sk", "id_ecdsa_sk"]
            .first { FileManager.default.fileExists(atPath: home.appendingPathComponent(".ssh/\($0)").path) }
            .map { "~/.ssh/\($0)" }
    }
}

/// 怎样到达服务器。
public struct Route: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case direct
        case socks5
        case http
        /// 经另一台已保存的服务器中转。
        case jump
    }

    public var kind: Kind
    public var host: String
    public var port: Int?
    public var user: String
    public var password: String
    public var jumpID: UUID?

    public init(
        kind: Kind = .direct, host: String = "", port: Int? = nil, user: String = "", password: String = "",
        jumpID: UUID? = nil
    ) {
        self.kind = kind
        self.host = host
        self.port = port
        self.user = user
        self.password = password
        self.jumpID = jumpID
    }
}

public struct Forward: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// 本机端口 → 服务器能访问到的地址。
        case local
        /// 服务器端口 → 本机能访问到的地址。
        case remote
        /// 本机 SOCKS5 代理，流量从服务器出去。
        case dynamic
    }

    public var id: UUID
    public var kind: Kind
    public var listenPort: Int
    public var targetHost: String
    public var targetPort: Int
    /// 打开着的规则在连接成功后自动生效。
    public var enabled: Bool
    /// 用户写的备注。
    public var note: String?

    public init(
        id: UUID = UUID(), kind: Kind = .local, listenPort: Int, targetHost: String = "127.0.0.1", targetPort: Int = 0,
        enabled: Bool = true, note: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.listenPort = listenPort
        self.targetHost = targetHost
        self.targetPort = targetPort
        self.enabled = enabled
        self.note = note
    }
}

// MARK: - 校验

extension Server {
    /// 保存前的检查。返回给用户看的问题，空数组表示可以保存。
    public var problems: [String] {
        var found: [String] = []
        if address.isEmpty { found.append(tr("还没有填地址")) }
        if !address.isEmpty, !Self.isSafeWord(address) { found.append(tr("地址里有不能用的字符")) }
        if !user.isEmpty, !Self.isSafeWord(user) { found.append(tr("用户名里有不能用的字符")) }
        if let port, !Self.isPort(port) { found.append(tr("端口要在 1 到 65535 之间")) }
        if login.method == .key {
            if login.keyPath.isEmpty { found.append(tr("还没有选密钥文件")) }
            if !Self.isSingleLine(login.keyPath) { found.append(tr("密钥路径里有不能用的字符")) }
        }
        switch route.kind {
        case .direct: break
        case .socks5, .http:
            if route.host.isEmpty || !Self.isSafeWord(route.host) { found.append(tr("代理地址没有填对")) }
            if !Self.isPort(route.port ?? 0) { found.append(tr("代理端口要在 1 到 65535 之间")) }
        case .jump:
            if route.jumpID == nil { found.append(tr("还没有选跳板机")) }
            if route.jumpID == id { found.append(tr("不能把自己当跳板机")) }
        }
        found += forwards.flatMap(\.problems)
        return found
    }

    static func isPort(_ value: Int) -> Bool { (1...65535).contains(value) }

    /// 这些值会写进 ssh 的配置文件和命令行，所以不允许空白、引号和开头的减号。
    static func isSafeWord(_ text: String) -> Bool {
        !text.hasPrefix("-") && !text.unicodeScalars.contains { scalar in
            CharacterSet.whitespacesAndNewlines.contains(scalar) || CharacterSet.controlCharacters.contains(scalar)
                || "\"'`\\$;&|<>(){}#%".unicodeScalars.contains(scalar)
        }
    }

    static func isSingleLine(_ text: String) -> Bool {
        !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || $0 == "\"" }
    }
}

extension Forward {
    public var problems: [String] {
        var found: [String] = []
        if !Server.isPort(listenPort) { found.append(tr("监听端口要在 1 到 65535 之间")) }
        if kind != .dynamic {
            if targetHost.isEmpty || !Server.isSafeWord(targetHost) { found.append(tr("目标地址没有填对")) }
            if !Server.isPort(targetPort) { found.append(tr("目标端口要在 1 到 65535 之间")) }
        }
        return found
    }

    /// 目标，写成“主机:端口”。
    public var destination: String { (targetHost.contains(":") ? "[\(targetHost)]" : targetHost) + ":\(targetPort)" }

    /// ssh 的 -L/-R/-D 参数。只监听回环地址，不把端口暴露给局域网。
    var sshArguments: [String] {
        switch kind {
        case .local: return ["-L", "127.0.0.1:\(listenPort):\(destination)"]
        case .remote: return ["-R", "127.0.0.1:\(listenPort):\(destination)"]
        case .dynamic: return ["-D", "127.0.0.1:\(listenPort)"]
        }
    }
}
