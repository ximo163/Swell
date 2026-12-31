import Foundation
import Observation

/// 定时采样一台服务器的健康状态。只占主连接上的一个通道。
@MainActor @Observable
public final class HealthMonitor {
    public enum State: Equatable, Sendable {
        case off
        case waiting
        case live
        /// 对方不是 Linux/macOS，或者没有可用的 sh。
        case unavailable(String)
    }

    public private(set) var state: State = .off
    /// CPU 已做平滑，免得瞬间的尖峰让状态来回跳。
    public private(set) var sample: HealthSample?
    public private(set) var cpuHistory: [Double] = []
    /// 每收到一次采样加一，界面用它来触发一次波动。
    public private(set) var beat = 0

    /// 采样间隔。界面不可见时调大，少打扰服务器。
    @ObservationIgnored public var interval: Duration = .seconds(3)

    @ObservationIgnored private var process: PipedProcess?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var asked: Double = 0
    @ObservationIgnored private var latency: Double?
    @ObservationIgnored private var hasAnswered = false
    @ObservationIgnored private var lastFrame: HealthFrame?

    init() {}

    func start(_ command: LaunchCommand) {
        stop()
        state = .waiting
        let process = PipedProcess(command)
        self.process = process
        task = Task { [weak self] in
            do {
                try process.start()
            } catch {
                self?.state = .unavailable(tr("探针没能启动"))
                return
            }
            let pacer = Task { [weak self] in
                // 头两次挨得近，尽快算出 CPU。
                var pause = Duration.seconds(1)
                while !Task.isCancelled, let self {
                    self.asked = Self.now
                    process.write(Data("\n".utf8))
                    try? await Task.sleep(for: pause)
                    pause = self.interval
                }
            }
            var parser = HealthFrameParser()
            for await chunk in process.output {
                for event in parser.feed(chunk) { self?.receive(event) }
            }
            pacer.cancel()
            guard !Task.isCancelled, let self else { return }
            switch self.state {
            case .waiting: self.state = .unavailable(tr("这台服务器不支持查看健康状态"))
            case .live: self.state = .unavailable(tr("健康采样中断了"))
            case .off, .unavailable: break
            }
        }
    }

    func stop() {
        task?.cancel()
        process?.stop()
        task = nil
        process = nil
        lastFrame = nil
        latency = nil
        hasAnswered = false
        sample = nil
        cpuHistory = []
        state = .off
    }

    private static var now: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    private func receive(_ event: HealthFrameParser.Event) {
        switch event {
        case .pong:
            // 第一次的等待里包含服务器启动 shell 的时间，不是网络延迟。
            if hasAnswered { latency = Self.now - asked }
            hasAnswered = true
        case .frame(var frame):
            if let system = frame.first("unsupported") {
                state = .unavailable(tr("还不支持查看 {0} 的健康状态", system))
                process?.stop()
                sample = nil
                return
            }
            frame.time = Self.now
            var next = HealthSample(frame, previous: lastFrame)
            lastFrame = frame
            next.latency = latency
            if let cpu = next.cpu {
                next.cpu = sample?.cpu.map { $0 * 0.5 + cpu * 0.5 } ?? cpu
                cpuHistory = (cpuHistory + [cpu]).suffix(48)
            }
            sample = next
            state = .live
            beat += 1
        }
    }
}
