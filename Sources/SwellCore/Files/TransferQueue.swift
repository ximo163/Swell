import Foundation
import Observation

/// 一次传输从哪里到哪里。没传完的存进配置，退出 App 之后还能接着传。
public struct TransferTicket: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var isUpload: Bool
    public var remote: String
    public var local: String
    public var isDirectory: Bool
}

public struct Transfer: Identifiable, Sendable {
    public enum Direction: Sendable { case upload, download }
    public enum State: Equatable, Sendable { case waiting, running, paused, done, failed(String), cancelled }

    public let ticket: TransferTicket
    public internal(set) var state: State = .waiting
    public internal(set) var done: Int64 = 0
    /// 下载文件夹时边走边数，会逐渐变大。
    public internal(set) var total: Int64 = 0
    /// 已经传好几个文件。
    public internal(set) var files = 0
    /// 字节每秒。不算续传时跳过的。
    public internal(set) var speed: Double = 0
    /// 这一次真正走了网络的字节数。
    var moved: Int64 = 0

    public var id: UUID { ticket.id }
    public var name: String { ticket.isUpload ? RemotePath.name(ticket.remote) : localURL.lastPathComponent }
    public var direction: Direction { ticket.isUpload ? .upload : .download }
    public var isDirectory: Bool { ticket.isDirectory }
    public var localURL: URL { URL(fileURLWithPath: ticket.local) }

    public var fraction: Double { total > 0 ? min(Double(done) / Double(total), 1) : (state == .done ? 1 : 0) }
    public var isActive: Bool { state == .waiting || state == .running }
    /// 可以从断的地方接着传。
    public var canResume: Bool {
        switch state {
        case .paused, .failed: true
        case .waiting, .running, .done, .cancelled: false
        }
    }
}

/// 一条连接上的传输列表，同时最多跑两个。
@MainActor @Observable
public final class TransferQueue {
    public private(set) var items: [Transfer] = []

    private enum Stop { case pause, interrupt, cancel }
    /// `hasRun`：以前传过，再传就是续传。
    private struct Job {
        var hasRun: Bool
        var finished: () -> Void
    }

    @ObservationIgnored private let client: () async throws -> SFTPClient
    @ObservationIgnored private let record: ([TransferTicket]) -> Void
    @ObservationIgnored private var jobs: [UUID: Job] = [:]
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var stops: [UUID: Stop] = [:]
    /// 正在跑的是不是要丢掉半截文件。
    @ObservationIgnored private var discards: [UUID: Locked<Bool>] = [:]
    /// 因为断线停下的，连上之后自动接着传。用户自己暂停的不算。
    @ObservationIgnored private var interrupted: Set<UUID> = []
    @ObservationIgnored private var recording: (task: Task<Void, Never>, isSoon: Bool)?

    init(client: @escaping () async throws -> SFTPClient, unfinished: [TransferTicket] = [], record: @escaping ([TransferTicket]) -> Void = { _ in }) {
        self.client = client
        self.record = record
        for ticket in unfinished {
            var item = Transfer(ticket: ticket)
            item.state = .paused
            items.append(item)
            jobs[ticket.id] = Job(hasRun: true, finished: {})
        }
    }

    public var active: [Transfer] { items.filter(\.isActive) }

    func upload(_ local: URL, to path: String, finished: @escaping () -> Void) {
        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: local.path, isDirectory: &isDirectory)
        enqueue(TransferTicket(isUpload: true, remote: path, local: local.path, isDirectory: isDirectory.boolValue), finished)
    }

    func download(_ entry: RemoteEntry, to local: URL, finished: @escaping () -> Void = {}) {
        enqueue(TransferTicket(isUpload: false, remote: entry.path, local: local.path, isDirectory: entry.isDirectory), finished)
    }

    /// 有没有哪个没传完的正要写到这里。
    func isWriting(to local: URL) -> Bool {
        items.contains { !$0.ticket.isUpload && $0.localURL.path == local.path && ($0.isActive || $0.canResume) }
    }

    // MARK: 控制

    /// 停下来，传好的部分留着。
    public func pause(_ id: UUID) { stop(id, .pause) }

    public func resume(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }), item.canResume, tasks[id] == nil else { return }
        interrupted.remove(id)
        update(id) { $0.state = .waiting }
        startNext()
    }

    /// 不要了。下载的半截文件清掉；文件夹里已经完整的文件留着。
    public func cancel(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        if item.canResume {
            update(id) { $0.state = .cancelled }
            cleanUp(item)
            save()
        } else {
            stop(id, .cancel)
        }
    }

    public func clearFinished() {
        for item in items where !item.isActive && item.state != .paused {
            if item.canResume { cleanUp(item) }
            jobs[item.id] = nil
        }
        items.removeAll { !$0.isActive && $0.state != .paused }
        save()
    }

    /// 连接断了：全部停下，等连上再说。
    func suspend() { for item in active { stop(item.id, .interrupt) } }

    func resumeInterrupted() { for id in items.map(\.id).reversed() where interrupted.contains(id) { resume(id) } }

    private func stop(_ id: UUID, _ stop: Stop) {
        if let task = tasks[id] {
            stops[id] = stop
            if stop == .cancel { discards[id]?.with { $0 = true } }
            task.cancel()
        } else if let item = items.first(where: { $0.id == id }), item.state == .waiting {
            update(id) { $0.state = stop == .cancel ? .cancelled : .paused }
            if stop == .interrupt { interrupted.insert(id) }
            if stop == .cancel, jobs[id]?.hasRun == true { cleanUp(item) }
            jobs[id]?.finished()
            save()
        }
    }

    private func cleanUp(_ item: Transfer) {
        guard !item.ticket.isUpload else { return }
        let ticket = item.ticket
        Task.detached { FileCopier.removePartials(of: ticket.remote, isDirectory: ticket.isDirectory, at: URL(fileURLWithPath: ticket.local)) }
    }

    // MARK: 执行

    private func enqueue(_ ticket: TransferTicket, _ finished: @escaping () -> Void) {
        items.insert(Transfer(ticket: ticket), at: 0)
        jobs[ticket.id] = Job(hasRun: false, finished: finished)
        startNext()
        save()
    }

    private func startNext() {
        // 新的插在最前面，所以从后往前就是先来先传。
        while tasks.count < 2, let item = items.last(where: { $0.state == .waiting && tasks[$0.id] == nil }) {
            update(item.id) { $0.state = .running }
            tasks[item.id] = Task { [weak self] in
                await self?.run(item)
                guard let self else { return }
                self.tasks[item.id] = nil
                self.jobs[item.id]?.finished()
                self.startNext()
                // 后面还有的话不急着记：清单里多几个已经传完的没关系，续传时会认出来。
                self.save(soon: self.active.isEmpty)
            }
        }
    }

    private func run(_ item: Transfer) async {
        let id = item.id
        let ticket = item.ticket
        let isResuming = jobs[id]?.hasRun ?? false
        jobs[id]?.hasRun = true
        let discard = Locked(false)
        discards[id] = discard
        let meter = ProgressMeter()
        let ticker = Task { [weak self] in
            var last = Int64(0)
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                let now = Double(meter.value.moved - last) * 5
                last = meter.value.moved
                self?.show(meter, on: id) { $0 == 0 ? now : $0 * 0.7 + now * 0.3 }
            }
        }
        var outcome = Transfer.State.done
        do {
            let copier = FileCopier(
                client: try await client(), meter: meter, isResuming: isResuming, keepsPartial: { discard.with { !$0 } })
            let local = URL(fileURLWithPath: ticket.local)
            if ticket.isUpload {
                // 从访达拖进来的文件可能需要显式取得访问权。
                let scoped = local.startAccess()
                defer { if scoped { local.stopAccess() } }
                try await copier.upload(local, to: ticket.remote)
            } else {
                try await copier.download(ticket.remote, isDirectory: ticket.isDirectory, to: local)
            }
        } catch {
            switch stops[id] {
            case .cancel: outcome = .cancelled
            case .pause: outcome = .paused
            case .interrupt:
                outcome = .paused
                interrupted.insert(id)
            case nil:
                if case SFTPError.disconnected = error {
                    outcome = .paused
                    interrupted.insert(id)
                } else {
                    outcome = .failed(error.localizedDescription)
                }
            }
        }
        stops[id] = nil
        discards[id] = nil
        ticker.cancel()
        show(meter, on: id) { _ in 0 }
        update(id) { $0.state = outcome }
        if outcome == .cancelled { cleanUp(item) }
    }

    private func show(_ meter: ProgressMeter, on id: UUID, speed: (Double) -> Double) {
        let value = meter.value
        update(id) {
            $0.done = value.done
            $0.total = value.total
            $0.files = value.files
            $0.moved = value.moved
            $0.speed = speed($0.speed)
        }
    }

    private func update(_ id: UUID, _ change: (inout Transfer) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }

    /// 把没传完的记下来。一次拖进来几百个文件时，攒一下只写一次盘。
    ///
    /// 每次都要重写整份清单，所以一个接一个传完时隔 5 秒才写一次。以前每 0.3 秒一次，
    /// 一次拖进来两千个文件，清单有 500 KB，传完要多写几十 MB。
    private func save(soon: Bool = true) {
        if let recording {
            guard soon, !recording.isSoon else { return }
            recording.task.cancel()
        }
        let task = Task { [weak self] in
            try? await Task.sleep(for: soon ? .milliseconds(300) : .seconds(5))
            guard !Task.isCancelled, let self else { return }
            self.recording = nil
            self.record(self.items.filter { $0.isActive || $0.canResume }.map(\.ticket))
        }
        recording = (task, soon)
    }
}

extension URL {
    fileprivate func startAccess() -> Bool {
        #if canImport(Darwin)
        startAccessingSecurityScopedResource()
        #else
        false
        #endif
    }

    fileprivate func stopAccess() {
        #if canImport(Darwin)
        stopAccessingSecurityScopedResource()
        #endif
    }
}
