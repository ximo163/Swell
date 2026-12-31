import Foundation

/// 运行期的临时目录和提问套接字。目录在系统的每用户临时区里，只有本用户能进。
@MainActor
final class Runtime {
    let helperPath: String
    private let root: URL
    private var server: LineServer?
    private var sessions: [String: WeakSession] = [:]
    private var count = 0

    private struct WeakSession { weak var value: Session? }

    init(helperPath: String, temporary: URL = FileManager.default.temporaryDirectory) {
        self.helperPath = helperPath
        root = temporary.appendingPathComponent("swell-\(ProcessInfo.processInfo.processIdentifier)")
        Self.cleanUp(temporary)
    }

    func newDirectory() -> URL {
        count += 1
        return root.appendingPathComponent(String(count))
    }

    /// 给一次连接发一个口令。连接结束后口令作废，拿到它也问不出密码。
    func register(_ session: Session) throws -> (socket: String, token: String) {
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = root.appendingPathComponent("ask").path
        if server == nil {
            server = try LineServer(path: path) { [weak self] line in
                let reply = await self?.reply(to: line) ?? .refused
                return (try? JSONEncoder().encode(reply)) ?? Data()
            }
        }
        unregister(session)
        let token = UUID().uuidString
        sessions[token] = WeakSession(value: session)
        return (path, token)
    }

    func unregister(_ session: Session) { sessions = sessions.filter { $0.value.value != nil && $0.value.value !== session } }

    private func reply(to line: Data) async -> AskReply {
        guard let request = try? JSONDecoder().decode(AskRequest.self, from: line), let session = sessions[request.token]?.value
        else { return .refused }
        return await session.respond(to: request)
    }

    func shutDown() {
        server?.stop()
        try? FileManager.default.removeItem(at: root)
    }

    /// 上次异常退出时，ssh 主连接可能还留着，占着转发的端口。找到它们并关掉。
    private static func cleanUp(_ temporary: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? []
        for name in names where name.hasPrefix("swell-") {
            guard let pid = Int32(name.dropFirst(6)), kill(pid, 0) != 0, errno == ESRCH else { continue }
            let folder = temporary.appendingPathComponent(name)
            Task.detached {
                for child in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
                    let socket = folder.appendingPathComponent(child).appendingPathComponent("m").path
                    guard FileManager.default.fileExists(atPath: socket) else { continue }
                    _ = try? await LaunchCommand(
                        path: SSHPlan.ssh, arguments: ["-F", "/dev/null", "-S", socket, "-O", "exit", "swell"], environment: [:]
                    ).run()
                }
                try? FileManager.default.removeItem(at: folder)
            }
        }
    }
}
