import Foundation
import Observation

/// 读写配置的方法。`Vault` 是正式实现。
public struct ConfigStorage: Sendable {
    public var load: @Sendable () throws -> SwellConfig
    public var save: @Sendable (SwellConfig) throws -> Void
    public var setAside: @Sendable () throws -> URL

    public init(
        load: @escaping @Sendable () throws -> SwellConfig, save: @escaping @Sendable (SwellConfig) throws -> Void,
        setAside: @escaping @Sendable () throws -> URL
    ) {
        self.load = load
        self.save = save
        self.setAside = setAside
    }

    #if canImport(CryptoKit)
    public init(vault: Vault) {
        self.init(load: vault.load, save: vault.save, setAside: vault.setAside)
    }
    #endif
}

/// 已保存的服务器。每次修改立即写盘。
@MainActor @Observable
public final class ServerLibrary {
    public enum State: Equatable, Sendable {
        case loading
        case ready
        /// 配置文件在，但打不开。此时不允许修改，免得覆盖它。
        case locked(String)
    }

    public private(set) var state: State = .loading
    public private(set) var servers: [Server] = []
    public private(set) var fontSize: Double = 13
    public private(set) var terminalFollowsSystem = false
    /// 最近一次写盘失败的原因。
    public var saveProblem: String?

    private let storage: ConfigStorage

    public init(storage: ConfigStorage) { self.storage = storage }

    /// 钥匙串可能弹窗等用户输入登录密码，所以放到后台线程读。
    public func load() async {
        state = .loading
        let storage = storage
        let result = await Task.detached { Result { try storage.load() } }.value
        switch result {
        case .success(let config):
            servers = config.servers
            fontSize = config.fontSize
            terminalFollowsSystem = config.terminalFollowsSystem ?? false
            state = .ready
        case .failure(let error):
            state = .locked(error.localizedDescription)
        }
    }

    /// 旧文件改名留着，从空配置重新开始。
    public func startOver() async {
        do {
            _ = try storage.setAside()
            await load()
        } catch {
            state = .locked(tr("旧配置没能改名：{0}", error.localizedDescription))
        }
    }

    public func server(_ id: UUID?) -> Server? { servers.first { $0.id == id } }

    /// 已有的更新，没有的加到末尾。
    public func save(_ server: Server) {
        if let index = servers.firstIndex(where: { $0.id == server.id }) {
            servers[index] = server
        } else {
            servers.append(server)
        }
        persist()
    }

    public func remove(_ id: UUID) {
        servers.removeAll { $0.id == id }
        persist()
    }

    public func move(_ id: UUID, by offset: Int) {
        guard let index = servers.firstIndex(where: { $0.id == id }), servers.indices.contains(index + offset) else { return }
        servers.swapAt(index, index + offset)
        persist()
    }

    /// 哪些服务器把它当跳板机。
    public func dependents(of id: UUID) -> [Server] {
        servers.filter { $0.route.kind == .jump && $0.route.jumpID == id }
    }

    public func setFontSize(_ size: Double) {
        fontSize = min(max(size, 9), 28)
        persist()
    }

    public func setTerminalFollowsSystem(_ value: Bool) {
        terminalFollowsSystem = value
        persist()
    }

    private func persist() {
        guard state == .ready else { return }
        var config = SwellConfig()
        config.servers = servers
        config.fontSize = fontSize
        config.terminalFollowsSystem = terminalFollowsSystem
        do {
            try storage.save(config)
            saveProblem = nil
        } catch {
            saveProblem = tr("配置没有存上：{0}", error.localizedDescription)
        }
    }
}
