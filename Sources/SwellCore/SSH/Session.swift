import Foundation
import Observation

/// 一个终端。界面据 `epoch` 判断要不要重新启动里面的进程：重连后加一，画面和回滚保留。
public struct TerminalTab: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let number: Int
    public internal(set) var epoch = 0
}

/// 到一台服务器的连接。终端、文件、健康、端口转发都走同一条 ssh 主连接。
@MainActor @Observable
public final class Session: Identifiable {
    public enum Phase: Equatable, Sendable {
        case idle
        case connecting
        case connected
        /// 没连上。
        case failed(String)
        /// 连上之后断了。
        case lost(String)
    }

    public nonisolated let id: UUID
    public private(set) var phase: Phase = .idle
    public private(set) var terminals: [TerminalTab] = []
    public var activeTerminal: UUID?
    public let forwards: Forwarder
    public let health = HealthMonitor()
    @ObservationIgnored public private(set) lazy var files = FileBrowser(
        client: { [weak self] in
            guard let self else { throw SFTPError.disconnected("") }
            return try await self.sftpClient(.browsing)
        },
        transferClient: { [weak self] in
            guard let self else { throw SFTPError.disconnected("") }
            return try await self.sftpClient(.transfers)
        },
        unfinished: library.unfinished(of: id), record: { [library, id] in library.setUnfinished($0, of: id) })

    @ObservationIgnored private let library: ServerLibrary
    @ObservationIgnored private let broker: AskBroker
    @ObservationIgnored private let runtime: Runtime
    @ObservationIgnored private var plan: SSHPlan?
    @ObservationIgnored private var master: PipedProcess?
    /// 看目录和传文件各用一条通道，传大文件时照样能翻目录。
    private enum SFTPUse { case browsing, transfers }
    @ObservationIgnored private var sftp: [SFTPUse: Task<SFTPClient, Error>] = [:]
    /// 每次连接加一，用来丢掉上一次连接迟到的回调。
    @ObservationIgnored private var attempt = 0
    /// 这次连接里已经用过的存好的密码；再被问到说明它不对。
    @ObservationIgnored private var usedSecrets: Set<String> = []
    @ObservationIgnored private var nextNumber = 1

    init(id: UUID, library: ServerLibrary, broker: AskBroker, runtime: Runtime, everyone: @escaping () -> [Forwarder]) {
        forwards = Forwarder(owner: id, library: library, everyone: everyone)
        self.id = id
        self.library = library
        self.broker = broker
        self.runtime = runtime
    }

    // MARK: 连接

    public func connect() {
        guard phase != .connecting, phase != .connected, let server = library.server(id) else { return }
        attempt += 1
        let mine = attempt
        phase = .connecting
        usedSecrets = []
        Task {
            do {
                try await establish(server, mine)
                guard mine == attempt else { return }
                phase = .connected
                master?.clearErrors()
                resumeTerminals()
                files.warmUp()
                if let plan, let master {
                    health.start(plan.exec(HealthProbe.command))
                    await forwards.start(plan, master)
                }
            } catch {
                guard mine == attempt else { return }
                tearDown()
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func establish(_ server: Server, _ mine: Int) async throws {
        let (askSocket, token) = try runtime.register(self)
        let plan = SSHPlan(
            hops: try SSHPlan.hops(to: server, in: library.servers), directory: runtime.newDirectory(),
            helperPath: runtime.helperPath, baseEnvironment: ProcessInfo.processInfo.environment, askSocket: askSocket,
            token: token)
        self.plan = plan
        try plan.write()

        let master = PipedProcess(plan.master)
        self.master = master
        try master.start()
        let ended = Locked(false)
        // 单独抓住 `forwards`：服务器被删掉时会话已经没了，仍要通知在等端口的规则。
        Task { [weak self, forwards] in
            await master.waitForExit()
            // 进程先退出，错误信息可能还差一点没读完。
            try? await Task.sleep(for: .milliseconds(50))
            ended.with { $0 = true }
            self?.masterEnded(mine)
            // ssh 真正退出之后，它占着的端口才空出来。
            forwards.announceRelease()
        }

        // 认证通过后 ssh 才会建控制套接字，它出现就是连上了。
        while true {
            try await Task.sleep(for: .milliseconds(80))
            guard mine == attempt else { throw CancellationError() }
            if ended.with({ $0 }) { throw SSHFailure.explain(master.errorText) }
            if FileManager.default.fileExists(atPath: plan.controlPath),
                let check = try? await plan.control("check").run(), check.status == 0 {
                return
            }
        }
    }

    private func masterEnded(_ mine: Int) {
        guard mine == attempt, phase == .connected else { return }
        let reason = SSHFailure.explain(master?.errorText ?? "")
        attempt += 1
        tearDown()
        phase = .lost(reason.isGeneric ? tr("和服务器的连接断开了。") : reason.message)
    }

    public func disconnect() {
        attempt += 1
        tearDown()
        terminals = []
        nextNumber = 1
        activeTerminal = nil
        phase = .idle
    }

    private func tearDown() {
        broker.dropAll(owner: id)
        runtime.unregister(self)
        health.stop()
        files.reset()
        for task in sftp.values { Task { try? await task.value.close() } }
        sftp = [:]
        forwards.stop()
        master?.stop()
        master = nil
        if let plan { try? FileManager.default.removeItem(at: plan.directory) }
        plan = nil
    }

    // MARK: 终端

    public func newTerminal() {
        guard phase == .connected else { return }
        let tab = TerminalTab(number: nextNumber)
        nextNumber += 1
        terminals.append(tab)
        activeTerminal = tab.id
    }

    public func closeTerminal(_ id: UUID) {
        guard let index = terminals.firstIndex(where: { $0.id == id }) else { return }
        terminals.remove(at: index)
        if activeTerminal == id { activeTerminal = terminals.indices.contains(index) ? terminals[index].id : terminals.last?.id }
        // 最后一个终端也关了，就是用完了。
        if terminals.isEmpty { disconnect() }
    }

    /// 终端里要跑的命令；没连上时为 nil。
    public var shellCommand: LaunchCommand? { phase == .connected ? plan?.shell : nil }

    /// 终端里的 ssh 结束了。用户敲了 exit 就关掉这一页；如果是连接断了则留着，等重连。
    public func terminalEnded(_ id: UUID, epoch: Int) {
        let mine = attempt
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard mine == attempt, phase == .connected, terminals.contains(where: { $0.id == id && $0.epoch == epoch }) else { return }
            closeTerminal(id)
        }
    }

    private func resumeTerminals() {
        if terminals.isEmpty { return newTerminal() }
        for index in terminals.indices { terminals[index].epoch += 1 }
    }

    // MARK: 文件

    /// 测试用。
    var sftpCommand: LaunchCommand? { plan?.sftp }

    private func sftpClient(_ use: SFTPUse) async throws -> SFTPClient {
        guard phase == .connected, let plan else { throw SFTPError.disconnected(tr("还没有连接服务器")) }
        if let opened = sftp[use] {
            let client = try await opened.value
            if await !client.isClosed { return client }
            // 这条通道自己断了（比如 sftp 进程被杀），连接还在，就再开一条。
            if sftp[use] == opened { sftp[use] = nil }
            return try await sftpClient(use)
        }
        let command = plan.sftp
        let task = Task { try await SFTPClient.open(command) }
        sftp[use] = task
        do {
            return try await task.value
        } catch {
            // 下次再打开时重试，而不是一直记着这次失败。
            if sftp[use] == task { sftp[use] = nil }
            throw error
        }
    }

    // MARK: 回答 ssh 的提问

    func respond(to request: AskRequest) async -> AskReply {
        guard phase == .connecting, let hop = plan?.hops.first(where: { $0.id.uuidString == request.hop }) else { return .refused }
        if request.kind == .proxy { return AskReply(ok: true, user: hop.route.user, value: hop.route.password) }

        switch AskPrompt(request.prompt) {
        case .hostKey(let algorithm, let fingerprint):
            let answer = await ask(hop, .hostKey(algorithm: algorithm, fingerprint: fingerprint))
            return AskReply(ok: answer != nil, value: "yes")
        case .password:
            return await secret(hop, saved: hop.login.password, name: "password") { .password(wasWrong: $0) } remember: {
                $0.login.password = $1
            }
        case .passphrase:
            return await secret(hop, saved: hop.login.passphrase, name: "passphrase") { .passphrase(wasWrong: $0) } remember: {
                $0.login.passphrase = $1
            }
        case .other(let prompt):
            guard let answer = await ask(hop, .code(prompt: prompt)) else { return .refused }
            return AskReply(ok: true, value: answer.text)
        }
    }

    private func secret(
        _ hop: Server, saved: String, name: String, _ kind: (Bool) -> Question.Kind, remember: (inout Server, String) -> Void
    ) async -> AskReply {
        let isFirst = usedSecrets.insert("\(hop.id) \(name)").inserted
        if isFirst, !saved.isEmpty { return AskReply(ok: true, value: saved) }
        guard let answer = await ask(hop, kind(!isFirst)) else { return .refused }
        if answer.remember, var server = library.server(hop.id) {
            remember(&server, answer.text)
            library.save(server)
        }
        return AskReply(ok: true, value: answer.text)
    }

    /// 问用户；用户取消就停止整次连接，不让 ssh 换个方式接着问。
    private func ask(_ hop: Server, _ kind: Question.Kind) async -> Answer? {
        let mine = attempt
        let answer = await broker.ask(Question(server: hop, kind: kind, owner: id))
        if answer == nil, mine == attempt { disconnect() }
        return answer
    }
}
