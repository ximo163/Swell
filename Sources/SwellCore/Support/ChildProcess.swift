import Foundation

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// 一个子进程。直接用 posix_spawn，不用 Foundation 的 `Process`：
/// 它在 Linux 上靠“子进程继承的套接字被关闭”判断退出，而 ssh 一启动就会关掉继承来的描述符，
/// 于是它误以为 ssh 已经结束，并卡住其它所有子进程的退出通知。
final class ChildProcess: @unchecked Sendable {
    private let pid: pid_t
    /// 还没回收时才能发信号，回收之后这个编号可能已经属于别的进程。
    private let isAlive = Locked(true)

    /// 三个描述符在子进程里依次成为标准输入、输出、错误；调用方负责关掉自己手里的那份。
    init(_ command: LaunchCommand, input: Int32, output: Int32, errors: Int32) throws {
        #if canImport(Darwin)
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        #else
        var actions = posix_spawn_file_actions_t()
        var attributes = posix_spawnattr_t()
        #endif
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        for (target, source) in [input, output, errors].enumerated() {
            posix_spawn_file_actions_adddup2(&actions, source, Int32(target))
        }

        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // App 自己忽略了 SIGPIPE，后台线程还可能屏蔽着信号，都不要传给子进程。
        var none = sigset_t()
        var restored = sigset_t()
        sigemptyset(&none)
        sigemptyset(&restored)
        sigaddset(&restored, SIGPIPE)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &restored)
        var flags = Int32(POSIX_SPAWN_SETSIGMASK) | Int32(POSIX_SPAWN_SETSIGDEF)
        #if canImport(Darwin)
        flags |= Int32(POSIX_SPAWN_CLOEXEC_DEFAULT)
        #endif
        posix_spawnattr_setflags(&attributes, Int16(flags))

        var arguments: [UnsafeMutablePointer<CChar>?] = ([command.path] + command.arguments).map { strdup($0) }
        var environment: [UnsafeMutablePointer<CChar>?] = command.environment.map { strdup("\($0.key)=\($0.value)") }
        arguments.append(nil)
        environment.append(nil)
        defer { (arguments + environment).forEach { free($0) } }
        var pid = pid_t()
        let status = posix_spawn(&pid, command.path, &actions, &attributes, &arguments, &environment)
        guard status == 0 else { throw SocketError("无法运行 {0}：{1}", command.path, String(cString: strerror(status))) }
        self.pid = pid
    }

    /// 阻塞到进程退出，返回退出码；被信号结束时为 128 加信号编号。只能调用一次。
    func waitForExit() -> Int32 {
        // 先等它退出但不回收，再在锁里回收，这样 `terminate` 不会碰到已经易主的编号。
        var info = siginfo_t()
        while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) != 0, errno == EINTR {}
        return isAlive.with { alive in
            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0, errno == EINTR {}
            alive = false
            return status & 0x7F == 0 ? status >> 8 & 0xFF : 128 + status & 0x7F
        }
    }

    func terminate() { isAlive.with { if $0 { kill(pid, SIGTERM) } } }
}

/// 一条管道的两端，都不会被不相干的子进程继承。
struct PipeEnds {
    let reading: Int32
    let writing: Int32

    init() throws {
        var ends: [Int32] = [0, 0]
        guard pipe(&ends) == 0 else { throw SocketError("无法创建管道") }
        for end in ends { _ = fcntl(end, F_SETFD, FD_CLOEXEC) }
        reading = ends[0]
        writing = ends[1]
    }
}

/// 在单独的线程上把描述符读到结束，然后关掉它。
func readToEnd(_ descriptor: Int32, _ body: @escaping @Sendable (Data) -> Void, finished: @escaping @Sendable () -> Void) {
    let thread = Thread {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count > 0 {
                body(Data(buffer[0..<count]))
            } else if count == 0 || errno != EINTR {
                break
            }
        }
        close(descriptor)
        finished()
    }
    thread.name = "swell.pipe.read"
    thread.start()
}
