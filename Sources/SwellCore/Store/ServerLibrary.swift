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

/// 侧栏里的一行。`depth` 是嵌套了几层。
public enum OutlineRow: Identifiable, Equatable, Sendable {
    case folder(Folder, depth: Int)
    case server(Server, depth: Int)

    public var id: UUID {
        switch self {
        case .folder(let folder, _): folder.id
        case .server(let server, _): server.id
        }
    }

    public var depth: Int {
        switch self {
        case .folder(_, let depth), .server(_, let depth): depth
        }
    }
}

/// 在后台按顺序写配置。读钥匙串、加密、写盘加起来要几十毫秒，放在主线程上，点一下文件夹都会卡。
private final class ConfigWriter: Sendable {
    private let storage: ConfigStorage
    private let queue = DispatchQueue(label: "swell.config", qos: .userInitiated)
    /// 还没写的那一份。来得比写得快时，只写最后一份。
    private let waiting = Locked<SwellConfig?>(nil)
    /// 盘上现在的那一份。内容没变就不写。
    private let written = Locked<SwellConfig?>(nil)

    init(_ storage: ConfigStorage) { self.storage = storage }

    func write(_ config: SwellConfig, done: @escaping @Sendable (Error?) -> Void) {
        let isQueued = waiting.with { waiting in
            defer { waiting = config }
            return waiting != nil
        }
        if isQueued { return }
        queue.async { [storage, waiting, written] in
            guard let config = waiting.with({ waiting in
                defer { waiting = nil }
                return waiting
            }), written.with({ $0 }) != config else { return }
            do {
                try storage.save(config)
                written.with { $0 = config }
                done(nil)
            } catch {
                done(error)
            }
        }
    }

    func finish() { queue.sync {} }
}

/// 已保存的服务器和文件夹，以及选项。每次修改马上在后台写盘。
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
    public private(set) var folders: [Folder] = []
    public private(set) var fontSize: Double = 13
    public private(set) var preferences = Preferences()
    @ObservationIgnored private var unfinished: [UUID: [TransferTicket]] = [:]
    /// 最近一次写盘失败的原因。
    public var saveProblem: String?

    private let storage: ConfigStorage
    private let writer: ConfigWriter

    public init(storage: ConfigStorage) {
        self.storage = storage
        writer = ConfigWriter(storage)
    }

    /// 钥匙串可能弹窗等用户输入登录密码，所以放到后台线程读。
    public func load() async {
        state = .loading
        let storage = storage
        let result = await Task.detached { Result { try storage.load() } }.value
        switch result {
        case .success(let config):
            servers = config.servers
            folders = config.folders ?? []
            fontSize = config.fontSize
            preferences = config.preferences ?? Preferences()
            // 更早的配置里连选项都没有，但已经存了服务器，说明不是新用户。
            if config.preferences == nil, !config.servers.isEmpty { preferences.theme = Preferences.original }
            unfinished = config.unfinished ?? [:]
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
        unfinished[id] = nil
        persist()
    }

    /// 在同一个文件夹里上移或下移。
    public func move(_ id: UUID, by offset: Int) {
        if let server = server(id) {
            let siblings = self.servers(in: home(of: server)).map(\.id)
            guard let other = Self.neighbour(of: id, by: offset, in: siblings), let from = servers.firstIndex(where: { $0.id == id }),
                let to = servers.firstIndex(where: { $0.id == other })
            else { return }
            servers.swapAt(from, to)
        } else if let folder = folder(id) {
            guard let other = Self.neighbour(of: id, by: offset, in: folders(in: home(of: folder)).map(\.id)),
                let from = folders.firstIndex(where: { $0.id == id }), let to = folders.firstIndex(where: { $0.id == other })
            else { return }
            folders.swapAt(from, to)
        }
        persist()
    }

    private static func neighbour(of id: UUID, by offset: Int, in list: [UUID]) -> UUID? {
        guard let index = list.firstIndex(of: id), list.indices.contains(index + offset) else { return nil }
        return list[index + offset]
    }

    /// 哪些服务器把它当跳板机。
    public func dependents(of id: UUID) -> [Server] {
        servers.filter { $0.route.kind == .jump && $0.route.jumpID == id }
    }

    // MARK: 文件夹

    public func folder(_ id: UUID?) -> Folder? { folders.first { $0.id == id } }

    /// 所在的文件夹；那个文件夹已经不在了，就算在最外层。
    private func home(of server: Server) -> UUID? { folder(server.folderID)?.id }
    private func home(of folder: Folder) -> UUID? { self.folder(folder.parentID)?.id }

    public func servers(in folder: UUID?) -> [Server] { servers.filter { home(of: $0) == folder } }
    public func folders(in parent: UUID?) -> [Folder] { folders.filter { home(of: $0) == parent } }

    /// 里面（包括子文件夹里）的全部服务器。
    public func allServers(in folder: UUID) -> [Server] {
        servers(in: folder) + folders(in: folder).flatMap { allServers(in: $0.id) }
    }

    /// 从最外层到它自己的名字，写成“公司 / 生产”。
    public func path(of id: UUID?) -> String {
        var names: [String] = []
        var next = folder(id)
        while let current = next {
            names.insert(current.name, at: 0)
            next = folder(current.parentID)
        }
        return names.joined(separator: " / ")
    }

    /// 侧栏从上到下的每一行：文件夹在前，收起来的不列出里面的。
    public var outline: [OutlineRow] { rows(in: nil, depth: 0) }

    private func rows(in parent: UUID?, depth: Int) -> [OutlineRow] {
        folders(in: parent).flatMap { folder in
            [.folder(folder, depth: depth)] + (folder.isCollapsed == true ? [] : rows(in: folder.id, depth: depth + 1))
        } + servers(in: parent).map { .server($0, depth: depth) }
    }

    /// 名字、地址、用户名或所在文件夹里有这些字的服务器。几个词用空格隔开，都要有。
    public func search(_ text: String) -> [Server] {
        let words = text.split(whereSeparator: \.isWhitespace)
        return servers.filter { server in
            let haystack = [server.name, server.address, server.user, path(of: server.folderID)].joined(separator: "\n")
            return words.allSatisfy { haystack.localizedCaseInsensitiveContains($0) }
        }
    }

    /// 能不能把文件夹放进 `parent`：不能放进自己或自己里面。
    public func canMove(_ folder: UUID, into parent: UUID?) -> Bool {
        var next = self.folder(parent)
        while let current = next {
            if current.id == folder { return false }
            next = self.folder(current.parentID)
        }
        return true
    }

    public func save(_ folder: Folder) {
        guard canMove(folder.id, into: folder.parentID) else { return }
        if let index = folders.firstIndex(where: { $0.id == folder.id }) { folders[index] = folder } else { folders.append(folder) }
        persist()
    }

    /// 只拆掉文件夹，里面的东西移到上一层。
    public func removeFolder(_ id: UUID) {
        guard let folder = folder(id) else { return }
        for index in servers.indices where servers[index].folderID == id { servers[index].folderID = folder.parentID }
        for index in folders.indices where folders[index].parentID == id { folders[index].parentID = folder.parentID }
        folders.removeAll { $0.id == id }
        persist()
    }

    /// 把服务器或文件夹放进另一个文件夹；nil 是最外层。
    public func move(_ id: UUID, into folder: UUID?) {
        if var server = server(id) {
            server.folderID = folder
            save(server)
        } else if var moved = self.folder(id) {
            moved.parentID = folder
            save(moved)
        }
    }

    // MARK: 没传完的

    func unfinished(of server: UUID) -> [TransferTicket] { unfinished[server] ?? [] }

    func setUnfinished(_ tickets: [TransferTicket], of server: UUID) {
        guard self.server(server) != nil, tickets != unfinished(of: server) else { return }
        unfinished[server] = tickets.isEmpty ? nil : tickets
        persist()
    }

    // MARK: 选项

    public func setFontSize(_ size: Double) {
        fontSize = min(max(size, 9), 28)
        persist()
    }

    public func setPreferences(_ change: (inout Preferences) -> Void) {
        change(&preferences)
        persist()
    }

    private func persist() {
        guard state == .ready else { return }
        var config = SwellConfig()
        config.servers = servers
        config.folders = folders
        config.fontSize = fontSize
        config.preferences = preferences
        config.unfinished = unfinished.isEmpty ? nil : unfinished
        writer.write(config) { [weak self] error in
            let problem = error?.localizedDescription
            Task { @MainActor [weak self] in
                let text = problem.map { tr("配置没有存上：{0}", $0) }
                if self?.saveProblem != text { self?.saveProblem = text }
            }
        }
    }

    /// 等正在写的写完。退出前调用。
    public func finishSaving() { writer.finish() }
}
