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
    private let exitSink: AsyncStream<Void>.Continuation
    private let command: LaunchCommand
    private let child = Locked<ChildProcess?>(nil)
    /// `total` 是一共收到过多少字节，`tail` 只留最后一段。
    private let errors = Locked((tail: Data(), total: 0))
    private let writer = DispatchQueue(label: "swell.pipe.write")
    /// 写入和关闭都排在 `writer` 上，不会写到已经关掉的描述符。关掉之后为 nil。
    private let input = Locked<Int32?>(nil)

    init(_ command: LaunchCommand) {
        self.command = command
        (output, sink) = AsyncStream.makeStream(of: Data.self)
        (exit, exitSink) = AsyncStream.makeStream(of: Void.self)
    }

    /// 等进程真正退出。不能拿“输出流结束”代替：`ssh -N` 登录成功后会把自己的标准输出关掉。
    func waitForExit() async { for await _ in exit {} }

    var pid: Int32? { child.with { $0?.pid } }

    var errorText: String { errorText(since: 0) }

    /// 记下现在的位置，之后用 `errorText(since:)` 只看新来的。
    var errorMark: Int { errors.with { $0.total } }

    func errorText(since mark: Int) -> String {
        errors.with { String(decoding: $0.tail.suffix(max($0.total - mark, 0)), as: UTF8.self) }
    }

    /// 忘掉到目前为止的错误输出（例如第一次输错密码时的提示），之后看到的才是新问题。
    func clearErrors() { errors.with { $0.tail = Data() } }

    func start() throws {
        let stdin = try PipeEnds()
        let stdout = try PipeEnds()
        let stderr = try PipeEnds()
        defer { for end in [stdin.reading, stdout.writing, stderr.writing] { close(end) } }
        let child: ChildProcess
        do {
            child = try ChildProcess(command, input: stdin.reading, output: stdout.writing, errors: stderr.writing)
        } catch {
            for end in [stdin.writing, stdout.reading, stderr.reading] { close(end) }
            sink.finish()
            exitSink.finish()
            throw error
        }
        self.child.with { $0 = child }
        input.with { $0 = stdin.writing }

        let errors = errors
        readToEnd(stderr.reading) { data in
            // 只留末尾，够看出原因就行。
            errors.with {
                $0.tail = Data(($0.tail + data).suffix(8192))
                $0.total += data.count
            }
        } finished: {}
        let sink = sink
        readToEnd(stdout.reading) { sink.yield($0) } finished: { sink.finish() }
        let exitSink = exitSink
        let waiter = Thread {
            _ = child.waitForExit()
            exitSink.finish()
        }
        waiter.name = "swell.child.wait"
        waiter.start()
    }

    func write(_ data: Data) {
        writer.async { [self] in if let descriptor = input.with({ $0 }) { _ = writeAll(descriptor, data) } }
    }

    /// 关掉输入并结束进程。
    func stop() {
        writer.async { [self] in
            if let descriptor = input.with({ $0 }) {
                input.with { $0 = nil }
                close(descriptor)
            }
        }
        child.with { $0?.terminate() }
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
