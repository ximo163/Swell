import Foundation
import Observation

public enum ForwardState: Equatable, Sendable {
    case off
    case starting
    /// 端口开了，正在确认能不能通到目标。
    case checking
    /// 端口开着，也确认过了。带着警告时，说明多半用不了。
    case on(ForwardWarning?)
    case failed(ForwardProblem)

    /// 端口开着，不管通不通。
    public var isOn: Bool {
        switch self {
        case .checking, .on: true
        case .off, .starting, .failed: false
        }
    }
    /// 开着，而且没发现问题。
    public var isGood: Bool { self == .on(nil) }
}

/// 一条服务器连接上的全部端口转发。
///
/// 同一台服务器开几个终端都共用这一份，所以页签之间不会抢端口。
/// 会抢端口的是：另一台服务器的规则、这台服务器的另一条规则、本机别的程序。每一种都要查清楚再告诉用户。
@MainActor @Observable
public final class Forwarder {
    public private(set) var states: [UUID: ForwardState] = [:]

    @ObservationIgnored private let owner: UUID
    @ObservationIgnored private let library: ServerLibrary
    /// 全部连接的转发，包括自己。
    @ObservationIgnored private let everyone: () -> [Forwarder]
    @ObservationIgnored private var link: (plan: SSHPlan, master: PipedProcess)?
    /// 每次连接或断开加一，用来丢掉迟到的结果。
    @ObservationIgnored private var generation = 0
    /// 开和关排成一队，免得连点几下时后发的先到。
    @ObservationIgnored private var line: Task<Void, Never>?
    /// 试连也排成一队：ssh 报告失败原因时不说是哪个目标，一次只试一个才对得上号。
    @ObservationIgnored private var checks: Task<Void, Never>?

    init(owner: UUID, library: ServerLibrary, everyone: @escaping () -> [Forwarder]) {
        self.owner = owner
        self.library = library
        self.everyone = everyone
    }

    // MARK: 给界面读

    public var rules: [Forward] { library.server(owner)?.forwards ?? [] }

    public func state(_ id: UUID) -> ForwardState { states[id] ?? .off }

    /// 打算开着的规则。
    public var wanted: [Forward] { rules.filter(\.enabled) }
    public var good: [Forward] { wanted.filter { state($0.id).isGood } }
    /// 端口开着，但用不了。
    public var doubtful: [Forward] { wanted.filter { if case .on(_?) = state($0.id) { true } else { false } } }
    public var failed: [Forward] { wanted.filter { if case .failed = state($0.id) { true } else { false } } }

    // MARK: 给界面调

    public func open(_ rule: Forward) async { await open(rule, quietly: false) }

    public func close(_ rule: Forward) async {
        await inLine { [self] in
            let wasOn = state(rule.id).isOn
            let mine = generation
            if wasOn, let link { _ = try? await link.plan.control("cancel", rule.sshArguments).run() }
            guard mine == generation else { return }
            states[rule.id] = .off
            if wasOn { announceRelease() }
        }
    }

    /// 规则改过并存好之后调用，`old` 是改之前的：去掉、关掉、改了端口的先关，新的再开，没动的不碰。
    public func apply(replacing old: [Forward]) async {
        func same(_ a: Forward, _ b: Forward) -> Bool { a.enabled == b.enabled && a.sshArguments == b.sshArguments }
        let new = rules
        for rule in old where rule.enabled && !new.contains(where: { $0.id == rule.id && same($0, rule) }) { await close(rule) }
        for rule in new where rule.enabled && !old.contains(where: { $0.id == rule.id && same($0, rule) }) { await open(rule) }
    }

    /// 用户按了重试。
    public func retry(_ rule: Forward) async {
        guard state(rule.id).isOn else { return await open(rule) }
        states[rule.id] = .checking
        check(rule)
    }

    /// 重新核对全部规则：没成的再试一次，开着的再确认一次目标。打开面板时调用，看到的就不是旧结果。
    public func recheck() async {
        for rule in wanted {
            if state(rule.id).isOn { check(rule) } else if state(rule.id) != .starting { await open(rule, quietly: true) }
        }
    }

    /// 端口正被另一台服务器的规则用着：让它让出来，改由这里转发。
    public func takeOver(_ rule: Forward) async {
        guard case .failed(.otherServer(let id, let other, _)) = state(rule.id),
            let holder = everyone().first(where: { $0.owner == id }), let theirs = holder.rules.first(where: { $0.id == other })
        else { return await open(rule) }
        await holder.handOver(theirs, to: self, rule)
        await open(rule)
        // 没接成就还给人家。
        if !state(rule.id).isOn { await holder.open(theirs) }
    }

    // MARK: 随连接开始和结束

    func start(_ plan: SSHPlan, _ master: PipedProcess) async {
        generation += 1
        let mine = generation
        link = (plan, master)
        for rule in wanted { states[rule.id] = .starting }
        // 前面几条打开时，后面的可能已经被用户关掉或删掉了。
        for rule in wanted where mine == generation && isWanted(rule) { await open(rule) }
    }

    func stop() {
        generation += 1
        link = nil
        states = [:]
    }

    /// 这台服务器占着的端口空出来了。别的连接里在等它的规则可以接上。
    func announceRelease() {
        for other in everyone() where other !== self { other.resume(after: owner) }
    }

    /// 等手上的事都做完。测试用。
    func settle() async {
        await line?.value
        await checks?.value
    }

    // MARK: 内部

    private func isWanted(_ rule: Forward) -> Bool { wanted.contains { $0.id == rule.id } }

    private func inLine(_ work: @escaping @MainActor () async -> Void) async {
        let previous = line
        let task = Task { @MainActor in
            await previous?.value
            await work()
        }
        line = task
        await task.value
    }

    /// `quietly`：自动重试时不先变成“正在打开”，免得界面闪一下。
    private func open(_ rule: Forward, quietly: Bool) async {
        await inLine { [self] in
            guard let link, !state(rule.id).isOn, !quietly || isWanted(rule) else { return }
            let mine = generation
            if !quietly { states[rule.id] = .starting }
            let result = await attempt(rule, link)
            guard mine == generation else { return }
            states[rule.id] = result
            if result.isOn { check(rule) }
        }
    }

    private func attempt(_ rule: Forward, _ link: (plan: SSHPlan, master: PipedProcess)) async -> ForwardState {
        if let holder = holderInSwell(of: rule) { return .failed(holder) }
        let mark = link.master.errorMark
        guard let result = try? await link.plan.control("forward", rule.sshArguments).run() else {
            return .failed(.other(tr("ssh 没能启动")))
        }
        if result.status == 0 { return .checking }
        // ssh 的主进程和传话的进程是两个，主进程的说明可能晚一点到。
        try? await Task.sleep(for: .milliseconds(80))
        return .failed(await diagnose(rule, link, mark: mark, answer: result.errors))
    }

    private func handOver(_ rule: Forward, to other: Forwarder, _ theirs: Forward) async {
        await inLine { [self] in
            guard let link, state(rule.id).isOn else { return }
            let mine = generation
            _ = try? await link.plan.control("cancel", rule.sshArguments).run()
            guard mine == generation else { return }
            states[rule.id] = .failed(.otherServer(id: other.owner, rule: theirs.id, title: other.title))
        }
    }

    private func resume(after id: UUID) {
        guard link != nil else { return }
        for rule in wanted {
            if case .failed(.otherServer(id, _, _)) = state(rule.id) { Task { await open(rule, quietly: true) } }
        }
    }

    // MARK: 查原因

    private var title: String { library.server(owner)?.title ?? "" }

    /// 这个端口是不是 Swell 自己的另一条规则占着。
    private func holderInSwell(of rule: Forward) -> ForwardProblem? {
        for other in everyone() {
            let isSelf = other === self
            // 服务器端的端口，只有连的是同一台机器才会撞上。
            if rule.kind == .remote, !isSelf, !isSameMachine(as: other) { continue }
            for candidate in other.rules
            where candidate.listenPort == rule.listenPort && (candidate.kind == .remote) == (rule.kind == .remote)
                && other.state(candidate.id).isOn && !(isSelf && candidate.id == rule.id) {
                return isSelf
                    ? .otherRule(destination: candidate.kind == .dynamic ? "SOCKS5" : candidate.destination)
                    : .otherServer(id: other.owner, rule: candidate.id, title: other.title)
            }
        }
        return nil
    }

    private func isSameMachine(as other: Forwarder) -> Bool {
        guard let mine = library.server(owner), let theirs = library.server(other.owner) else { return false }
        return mine.address == theirs.address && (mine.port ?? 22) == (theirs.port ?? 22)
    }

    private func diagnose(
        _ rule: Forward, _ link: (plan: SSHPlan, master: PipedProcess), mark: Int, answer: String
    ) async -> ForwardProblem {
        if let holder = holderInSwell(of: rule) { return holder }
        let detail = answer.split(whereSeparator: \.isNewline).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""

        if rule.kind == .remote {
            guard let listing = try? await link.plan.exec(RemotePorts.command).run(timeout: 8), listing.status == 0 else {
                return .other(detail)
            }
            if let holder = RemotePorts.holder(of: rule.listenPort, in: listing.output) { return .usedOnServer(program: holder.name) }
            if rule.listenPort < 1024, library.server(owner)?.user != "root" { return .needsRoot }
            return .forbidden
        }

        if let program = await LocalPorts.holders(of: rule.listenPort).first { return .usedByProgram(program) }
        let said = link.master.errorText(since: mark)
        if said.contains(":\(rule.listenPort): Permission denied") || said.contains("Privileged ports") { return .needsAdmin }
        if said.contains("Address already in use") { return .usedByHidden }
        return .other(said.split(whereSeparator: \.isNewline).first.map(String.init) ?? detail)
    }

    // MARK: 确认真的能用

    /// 端口开了不等于通了：ssh 不管目标在不在都会说成功。实际试连一次才知道。
    private func check(_ rule: Forward) {
        let previous = checks
        let mine = generation
        checks = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, mine == self.generation, let link = self.link, self.state(rule.id).isOn else { return }
            let warning = await self.inspect(rule, link)
            guard mine == self.generation, self.state(rule.id).isOn else { return }
            self.states[rule.id] = .on(warning)
        }
    }

    private func inspect(_ rule: Forward, _ link: (plan: SSHPlan, master: PipedProcess)) async -> ForwardWarning? {
        switch rule.kind {
        case .remote:
            return await TargetCheck.fromHere(rule.targetHost, rule.targetPort)
                .map { .target($0, address: rule.destination, fromServer: false) }
        case .local:
            switch await TargetCheck.fromServer(rule.destination, link.plan, link.master) {
            case .forbidden: return .forbidden
            case .trouble(let trouble): return .target(trouble, address: rule.destination, fromServer: true)
            case .reached: break
            }
        case .dynamic:
            // 没有固定目标。挑一个几乎肯定没人听的端口：被拒绝连接也说明 sshd 肯放行。
            if await TargetCheck.fromServer("127.0.0.1:1", link.plan, link.master) == .forbidden { return .forbidden }
        }
        let mine = link.master.pid
        return await LocalPorts.holders(of: rule.listenPort).first { $0.pid != mine }.map { .shared($0, port: rule.listenPort) }
    }
}
