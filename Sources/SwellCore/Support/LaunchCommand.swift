import Foundation

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// 一条待执行的命令。核心层只描述怎么启动，终端那条由界面层放进伪终端里跑。
public struct LaunchCommand: Sendable, Equatable {
    public var path: String
    public var arguments: [String]
    public var environment: [String: String]

    public init(path: String, arguments: [String], environment: [String: String]) {
        self.path = path
        self.arguments = arguments
        self.environment = environment
    }
}

/// 加锁的小盒子，给跨线程的回调用。
final class Locked<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()

    init(_ value: Value) { self.value = value }

    @discardableResult
    func with<R>(_ body: (inout Value) throws -> R) rethrows -> R {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
}

struct CommandResult: Sendable {
    var status: Int32
    var output: String
    var errors: String
}

extension LaunchCommand {
    /// 跑完并收集输出。只用于很快结束的命令（如 ssh -O）；不一定会结束的要给 `timeout`（秒），到时间就结束它。
    func run(timeout: Double? = nil) async throws -> CommandResult {
        let stdout = try PipeEnds()
        let stderr = try PipeEnds()
        let nothing = open("/dev/null", O_RDONLY | O_CLOEXEC)
        let child: ChildProcess
        do {
            defer { for end in [nothing, stdout.writing, stderr.writing] { close(end) } }
            child = try ChildProcess(self, input: nothing, output: stdout.writing, errors: stderr.writing)
        } catch {
            for end in [stdout.reading, stderr.reading] { close(end) }
            throw error
        }
        if let timeout { DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { child.terminate() } }
        let output = Locked(Data())
        let errors = Locked(Data())
        return await withCheckedContinuation { continuation in
            let group = DispatchGroup()
            for (descriptor, box) in [(stdout.reading, output), (stderr.reading, errors)] {
                group.enter()
                readToEnd(descriptor) { data in box.with { $0.append(data) } } finished: { group.leave() }
            }
            group.notify(queue: .global()) {
                continuation.resume(returning: CommandResult(
                    status: child.waitForExit(), output: String(decoding: output.with { $0 }, as: UTF8.self),
                    errors: String(decoding: errors.with { $0 }, as: UTF8.self)))
            }
        }
    }
}
