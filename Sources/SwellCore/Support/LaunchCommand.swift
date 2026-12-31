import Foundation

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

    func makeProcess() -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = environment
        return process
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
    /// 跑完并收集输出。只用于很快结束的命令（如 ssh -O）。
    func run() async throws -> CommandResult {
        let command = self
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                let process = command.makeProcess()
                let out = Pipe()
                let err = Pipe()
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = out
                process.standardError = err
                // 不用 waitUntilExit：它依赖当前线程的 RunLoop，在 Linux 的后台线程上不可靠。
                let exited = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in exited.signal() }
                do {
                    try DispatchQueue.main.sync { try process.run() }
                } catch {
                    continuation.resume(throwing: error)
                    return
                }
                let errors = Locked(Data())
                let group = DispatchGroup()
                DispatchQueue.global().async(group: group) {
                    let data = err.fileHandleForReading.readDataToEndOfFile()
                    errors.with { $0 = data }
                }
                let output = out.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                exited.wait()
                continuation.resume(returning: CommandResult(
                    status: process.terminationStatus,
                    output: String(decoding: output, as: UTF8.self),
                    errors: String(decoding: errors.with { $0 }, as: UTF8.self)))
            }
        }
    }
}
