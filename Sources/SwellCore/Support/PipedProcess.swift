import Foundation

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// 长时间运行、通过管道对话的子进程。输出按到达顺序从 `output` 读出。
final class PipedProcess: @unchecked Sendable {
    let output: AsyncStream<Data>
    private let sink: AsyncStream<Data>.Continuation
    private let exit: AsyncStream<Void>
    private let process: Process
    private let stdin = Pipe()
    private let stdout = Pipe()
    private let stderr = Pipe()
    private let writer = DispatchQueue(label: "swell.pipe.write")
    private let errors = Locked(Data())
    private let inputClosed = Locked(false)

    init(_ command: LaunchCommand) {
        process = command.makeProcess()
        (output, sink) = AsyncStream.makeStream(of: Data.self)
        let (exit, exitSink) = AsyncStream.makeStream(of: Void.self)
        self.exit = exit
        process.terminationHandler = { _ in exitSink.finish() }
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
    }

    /// 等进程真正退出。不能拿“输出流结束”代替：`ssh -N` 登录成功后会把自己的标准输出关掉。
    func waitForExit() async { for await _ in exit {} }

    var errorText: String { errors.with { String(decoding: $0, as: UTF8.self) } }

    /// 忘掉到目前为止的错误输出（例如第一次输错密码时的提示），之后看到的才是新问题。
    func clearErrors() { errors.with { $0 = Data() } }

    func start() throws {
        do {
            try process.run()
        } catch {
            sink.finish()
            throw error
        }
        let errors = errors
        Self.readAll(stderr) { data in
            // 只留末尾，够看出原因就行。
            errors.with { $0 = ($0 + data).suffix(8192) }
        } finished: {}
        let sink = sink
        Self.readAll(stdout) { sink.yield($0) } finished: { sink.finish() }
    }

    private static func readAll(
        _ pipe: Pipe, _ body: @escaping @Sendable (Data) -> Void, finished: @escaping @Sendable () -> Void
    ) {
        let thread = Thread {
            let descriptor = pipe.fileHandleForReading.fileDescriptor
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            while true {
                let count = read(descriptor, &buffer, buffer.count)
                if count > 0 {
                    body(Data(buffer[0..<count]))
                } else if count == 0 || errno != EINTR {
                    break
                }
            }
            withExtendedLifetime(pipe) {}
            finished()
        }
        thread.name = "swell.pipe.read"
        thread.start()
    }

    func write(_ data: Data) {
        writer.async { [self] in
            guard !inputClosed.with({ $0 }) else { return }
            _ = writeAll(stdin.fileHandleForWriting.fileDescriptor, data)
        }
    }

    /// 关掉输入并结束进程。
    func stop() {
        writer.async { [self] in
            let wasClosed = inputClosed.with { closed in
                defer { closed = true }
                return closed
            }
            if !wasClosed { try? stdin.fileHandleForWriting.close() }
        }
        if process.isRunning { process.terminate() }
    }
}

/// 写完全部字节；对端已关闭时返回 false。
func writeAll(_ descriptor: Int32, _ data: Data) -> Bool {
    data.withUnsafeBytes { raw in
        var offset = 0
        while offset < raw.count {
            let count = write(descriptor, raw.baseAddress! + offset, raw.count - offset)
            if count > 0 {
                offset += count
            } else if count < 0, errno == EINTR {
                continue
            } else {
                return false
            }
        }
        return true
    }
}
