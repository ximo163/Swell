import Foundation
import Observation

public struct Transfer: Identifiable, Sendable {
    public enum Direction: Sendable { case upload, download }
    public enum State: Equatable, Sendable { case waiting, running, done, failed(String), cancelled }

    public let id = UUID()
    public let name: String
    public let direction: Direction
    public internal(set) var state: State = .waiting
    public internal(set) var done: Int64 = 0
    /// 文件夹边走边数，会逐渐变大。
    public internal(set) var total: Int64 = 0
    /// 字节每秒。
    public internal(set) var speed: Double = 0
    /// 下载完成后的本机位置。
    public internal(set) var localURL: URL?

    public var fraction: Double { total > 0 ? min(Double(done) / Double(total), 1) : (state == .done ? 1 : 0) }
    public var isActive: Bool { state == .waiting || state == .running }
}

/// 一条连接上的传输列表，同时最多跑两个。
@MainActor @Observable
public final class TransferQueue {
    public private(set) var items: [Transfer] = []

    @ObservationIgnored private let client: () async throws -> SFTPClient
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var waiting: [(id: UUID, work: (FileCopier) async throws -> Void, finished: () -> Void)] = []

    init(client: @escaping () async throws -> SFTPClient) { self.client = client }

    public var active: [Transfer] { items.filter(\.isActive) }

    func upload(_ local: URL, to path: String, finished: @escaping () -> Void) {
        // 从访达拖进来的文件可能需要显式取得访问权。
        enqueue(Transfer(name: RemotePath.name(path), direction: .upload), finished: finished) { copier in
            let scoped = local.startAccess()
            defer { if scoped { local.stopAccess() } }
            try await copier.upload(local, to: path)
        }
    }

    func download(_ entry: RemoteEntry, to local: URL, finished: @escaping () -> Void = {}) {
        var item = Transfer(name: local.lastPathComponent, direction: .download)
        item.localURL = local
        enqueue(item, finished: finished) { try await $0.download(entry, to: local) }
    }

    public func cancel(_ id: UUID) {
        if let index = waiting.firstIndex(where: { $0.id == id }) {
            let entry = waiting.remove(at: index)
            update(id) { $0.state = .cancelled }
            entry.finished()
        }
        tasks[id]?.cancel()
    }

    public func clearFinished() { items.removeAll { !$0.isActive } }

    func cancelAll() { for item in active { cancel(item.id) } }

    private func enqueue(_ item: Transfer, finished: @escaping () -> Void, _ work: @escaping (FileCopier) async throws -> Void) {
        items.insert(item, at: 0)
        waiting.append((item.id, work, finished))
        startNext()
    }

    private func startNext() {
        while tasks.count < 2, !waiting.isEmpty {
            let entry = waiting.removeFirst()
            tasks[entry.id] = Task { [weak self] in
                await self?.run(entry.id, entry.work)
                entry.finished()
                self?.tasks[entry.id] = nil
                self?.startNext()
            }
        }
    }

    private func run(_ id: UUID, _ work: (FileCopier) async throws -> Void) async {
        update(id) { $0.state = .running }
        let meter = ProgressMeter()
        let ticker = Task { [weak self] in
            var last = Int64(0)
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                let value = meter.value
                self?.update(id) {
                    $0.done = value.done
                    $0.total = value.total
                    let now = Double(value.done - last) * 5
                    $0.speed = $0.speed == 0 ? now : $0.speed * 0.7 + now * 0.3
                }
                last = value.done
            }
        }
        var outcome = Transfer.State.done
        do {
            try await work(FileCopier(client: try await client(), meter: meter))
        } catch is CancellationError {
            outcome = .cancelled
        } catch {
            outcome = Task.isCancelled ? .cancelled : .failed(error.localizedDescription)
        }
        ticker.cancel()
        let value = meter.value
        update(id) {
            $0.done = value.done
            $0.total = value.total
            $0.speed = 0
            $0.state = outcome
        }
    }

    private func update(_ id: UUID, _ change: (inout Transfer) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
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
