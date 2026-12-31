import XCTest

@testable import SwellCore

/// 对着真的 sshd 和代理跑。环境由 scripts/ssh-fixture.sh 准备；没有环境时跳过，CI 上则必须有。
@MainActor
final class ConnectionTests: XCTestCase {
    private struct Fixture {
        let port: Int
        let user: String
        let password: String
        let key: String
        let helper: String
        let proxyPort: Int

        static func load() throws -> Fixture {
            let env = ProcessInfo.processInfo.environment
            guard let port = env["SWELL_TEST_PORT"].flatMap(Int.init), let user = env["SWELL_TEST_USER"],
                let password = env["SWELL_TEST_PASSWORD"], let key = env["SWELL_TEST_KEY"], let helper = env["SWELL_HELPER"],
                let proxyPort = env["SWELL_TEST_PROXY_PORT"].flatMap(Int.init)
            else {
                if env["CI"] != nil { XCTFail("CI 上应当备好 ssh 环境") }
                throw XCTSkip("没有 ssh 测试环境")
            }
            return Fixture(port: port, user: user, password: password, key: key, helper: helper, proxyPort: proxyPort)
        }

        func server(_ name: String, address: String = "127.0.0.1", method: Login.Method = .key) -> Server {
            Server(
                name: name, address: address, port: port, user: user,
                login: Login(method: method, password: method == .password ? password : "", keyPath: method == .key ? key : ""))
        }
    }

    private var fixture: Fixture!
    private var workspace: Workspace!
    private var saved = Locked(SwellConfig())
    private var asked: [Question.Kind] = []
    private var answering: Task<Void, Never>?

    override func setUp() async throws {
        fixture = try Fixture.load()
        saved = Locked(SwellConfig())
        let saved = saved
        workspace = Workspace(
            storage: ConfigStorage(load: { saved.with { $0 } }, save: { new in saved.with { $0 = new } }, setAside: { URL(fileURLWithPath: "/") }),
            helperPath: fixture.helper)
        await workspace.library.load()
        asked = []
        answer { _ in Answer(text: "") }
    }

    override func tearDown() async throws {
        answering?.cancel()
        workspace?.shutDown()
    }

    /// 替用户回答问题。
    private func answer(_ reply: @escaping (Question.Kind) -> Answer?) {
        answering?.cancel()
        answering = Task { [weak self] in
            while !Task.isCancelled {
                if let self, let question = self.workspace.broker.current {
                    self.asked.append(question.kind)
                    if let answer = reply(question.kind) {
                        self.workspace.broker.answer(question.id, answer)
                    } else {
                        self.workspace.broker.cancel(question.id)
                    }
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    private func wait(_ what: String, seconds: Double = 25, line: UInt = #line, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("等不到：\(what)", line: line)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    @discardableResult
    private func connect(_ server: Server, line: UInt = #line) async throws -> Session {
        workspace.library.save(server)
        let session = workspace.session(server.id)
        session.connect()
        try await wait("连接有结果", line: line) { session.phase != .connecting }
        XCTAssertEqual(session.phase, .connected, line: line)
        return session
    }

    /// 从本机端口读一行，用来确认转发真的通了。
    private func banner(port: Int) async throws -> String {
        let result = try await LaunchCommand(
            path: "/bin/sh", arguments: ["-c", "nc -w 3 127.0.0.1 \(port) </dev/null | head -n 1"], environment: ["PATH": "/usr/bin:/bin"]
        ).run()
        return result.output
    }

    private func remote(_ session: Session, _ command: String) async throws -> String {
        // 走终端那条命令，等同用户在终端里输入。
        let shell = try XCTUnwrap(session.shellCommand)
        let process = PipedProcess(shell)
        try process.start()
        process.write(Data("\(command); exit\n".utf8))
        var output = Data()
        for await chunk in process.output { output.append(chunk) }
        return String(decoding: output, as: UTF8.self)
    }

    // MARK: 连接

    func testKeyLoginShellAndHealth() async throws {
        let session = try await connect(fixture.server("key"))
        XCTAssertEqual(session.terminals.count, 1)
        let output = try await remote(session, "echo result=$((40+2)); stty size")
        XCTAssertTrue(output.contains("result=42"), output)

        try await wait("健康采样") { session.health.beat >= 3 }
        let sample = try XCTUnwrap(session.health.sample)
        XCTAssertNotNil(sample.cpu)
        XCTAssertGreaterThan(try XCTUnwrap(sample.memory), 0.01)
        XCTAssertGreaterThan(try XCTUnwrap(sample.disk), 0.01)
        XCTAssertGreaterThan(try XCTUnwrap(sample.cores), 0)
        XCTAssertGreaterThan(try XCTUnwrap(sample.uptime), 1)
        XCTAssertLessThan(try XCTUnwrap(sample.latency), 2)

        session.disconnect()
        XCTAssertEqual(session.phase, .idle)
        XCTAssertNil(session.shellCommand)
    }

    func testPasswordIsAskedWhenTheSavedOneIsWrongAndCanBeRemembered() async throws {
        var server = fixture.server("password", method: .password)
        server.login.password = "wrong"
        let password = fixture.password
        answer { kind in
            if case .password = kind { return Answer(text: password, remember: true) }
            return Answer(text: "")
        }
        let session = try await connect(server)
        XCTAssertTrue(asked.contains(.password(wasWrong: true)))
        XCTAssertEqual(saved.with { $0.servers.first?.login.password }, password)

        session.disconnect()
        asked = []
        try await connect(XCTUnwrap(workspace.library.server(server.id)))
        XCTAssertEqual(asked, [], "记住之后不该再问")
    }

    func testCancellingAQuestionStopsTheConnection() async throws {
        var server = fixture.server("cancel", method: .password)
        server.login.password = ""
        answer { kind in if case .hostKey = kind { Answer(text: "") } else { nil } }
        workspace.library.save(server)
        let session = workspace.session(server.id)
        session.connect()
        try await wait("取消后停下") { session.phase == .idle }
        XCTAssertTrue(asked.contains(.password(wasWrong: false)))
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNil(workspace.broker.current, "取消后不该接着问")
    }

    func testRefusedConnectionExplainsItself() async throws {
        var server = fixture.server("refused")
        server.port = 1
        workspace.library.save(server)
        let session = workspace.session(server.id)
        session.connect()
        try await wait("失败") { if case .failed = session.phase { true } else { false } }
        XCTAssertEqual(session.phase, .failed(tr("服务器在，但这个端口没有 SSH 服务。请检查端口。")))
    }

    func testLostConnectionCanBeResumed() async throws {
        let session = try await connect(fixture.server("lost"))
        let tab = try XCTUnwrap(session.terminals.first)
        // 从服务器那头掐断：结束负责这条连接的 sshd 进程。
        _ = try? await remote(session, "kill -9 $(ps -o ppid= -p $$)")
        try await wait("发现断线") { if case .lost = session.phase { true } else { false } }
        XCTAssertEqual(session.terminals.map(\.id), [tab.id], "断线后终端要留着")

        session.connect()
        try await wait("重新连上") { session.phase == .connected }
        XCTAssertEqual(session.terminals.first?.id, tab.id)
        XCTAssertEqual(session.terminals.first?.epoch, tab.epoch + 1)
    }

    // MARK: 代理和跳板

    func testProxies() async throws {
        for kind in [Route.Kind.socks5, .http] {
            var server = fixture.server("proxy \(kind.rawValue)")
            server.route = Route(kind: kind, host: "127.0.0.1", port: fixture.proxyPort, user: "proxy", password: "p@ss word")
            let session = try await connect(server)
            let output = try await remote(session, "echo via=$((1+1))")
            XCTAssertTrue(output.contains("via=2"))
            session.disconnect()

            server.route.password = "nope"
            workspace.library.save(server)
            session.connect()
            try await wait("代理拒绝") { if case .failed = session.phase { true } else { false } }
            XCTAssertEqual(session.phase, .failed(tr("代理的用户名或密码不对")))
        }
    }

    func testJumpHost() async throws {
        let first = fixture.server("jump", address: "localhost", method: .password)
        workspace.library.save(first)
        var second = fixture.server("behind")
        second.route = Route(kind: .jump, jumpID: first.id)
        let session = try await connect(second)
        let output = try await remote(session, "echo hop=$((3*3))")
        XCTAssertTrue(output.contains("hop=9"))
    }

    // MARK: 端口转发

    func testForwards() async throws {
        var server = fixture.server("forwards")
        let saved = Forward(kind: .local, listenPort: 21001, targetHost: "127.0.0.1", targetPort: fixture.port)
        let off = Forward(kind: .local, listenPort: 21002, targetHost: "127.0.0.1", targetPort: fixture.port, enabled: false)
        server.forwards = [saved, off]
        let session = try await connect(server)
        try await wait("自动打开") { session.forwardState(saved.id) == .on }
        XCTAssertEqual(session.forwardState(off.id), .off)
        let first = try await banner(port: 21001)
        XCTAssertTrue(first.hasPrefix("SSH-2.0"), first)

        await session.setForward(saved, on: false)
        let closed = try await banner(port: 21001)
        XCTAssertEqual(closed, "")

        let reverse = Forward(kind: .remote, listenPort: 21003, targetHost: "127.0.0.1", targetPort: fixture.port)
        await session.setForward(reverse, on: true)
        XCTAssertEqual(session.forwardState(reverse.id), .on)
        let second = try await banner(port: 21003)
        XCTAssertTrue(second.hasPrefix("SSH-2.0"), second)

        let taken = Forward(kind: .local, listenPort: fixture.port, targetHost: "127.0.0.1", targetPort: 80)
        await session.setForward(taken, on: true)
        guard case .failed = session.forwardState(taken.id) else { return XCTFail("端口被占用时应当报错") }
        XCTAssertEqual(session.phase, .connected, "转发失败不该影响连接")

        // 动态转发本身就是一个 SOCKS5 代理，正好拿来当另一台服务器的线路。
        let socks = Forward(kind: .dynamic, listenPort: 21004)
        await session.setForward(socks, on: true)
        XCTAssertEqual(session.forwardState(socks.id), .on)
        var through = fixture.server("through")
        through.route = Route(kind: .socks5, host: "127.0.0.1", port: 21004)
        try await connect(through)
    }

    // MARK: 文件

    func testFiles() async throws {
        let session = try await connect(fixture.server("files"))
        let files = session.files
        await files.openIfNeeded()
        XCTAssertNil(files.problem)
        let home = files.path
        XCTAssertTrue(home.hasPrefix("/"))

        let name = "swell-test-\(UUID().uuidString.prefix(8))"
        await files.makeFolder(name)
        await files.open(RemotePath.join(home, name))
        XCTAssertEqual(files.path, RemotePath.join(home, name))
        XCTAssertTrue(files.entries.isEmpty)

        // 本机准备：一个大文件，一个带空目录、空文件、中文名的文件夹。
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let tree = local.appendingPathComponent("资料 夹")
        try FileManager.default.createDirectory(at: tree.appendingPathComponent("空"), withIntermediateDirectories: true)
        let big = Data((0..<(20 * 1024 * 1024 + 123)).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 9) })
        try big.write(to: local.appendingPathComponent("big.bin"))
        try Data("第一行\n".utf8).write(to: tree.appendingPathComponent("说明.txt"))
        try Data().write(to: tree.appendingPathComponent("empty"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tree.appendingPathComponent("说明.txt").path)

        files.upload([local.appendingPathComponent("big.bin"), tree])
        try await wait("上传完", seconds: 60) { files.transfers.active.isEmpty && files.transfers.items.count == 2 }
        XCTAssertEqual(files.transfers.items.map(\.state), [.done, .done])
        await files.refresh()
        XCTAssertEqual(files.entries.map(\.name), ["资料 夹", "big.bin"])
        XCTAssertEqual(files.entries.last?.attributes.size, UInt64(big.count))

        // 重名时先问；两个都留。
        files.upload([local.appendingPathComponent("big.bin")])
        XCTAssertEqual(files.overwrite?.names, ["big.bin"])
        files.resolveOverwrite(.keepBoth)
        try await wait("第二份", seconds: 60) { files.transfers.active.isEmpty }
        await files.refresh()
        XCTAssertEqual(files.entries.map(\.name), ["资料 夹", "big 2.bin", "big.bin"])

        let back = local.appendingPathComponent("back")
        try FileManager.default.createDirectory(at: back, withIntermediateDirectories: true)
        files.transfers.clearFinished()
        files.download(files.entries, to: back)
        try await wait("下载完", seconds: 60) { files.transfers.active.isEmpty && files.transfers.items.count == 3 }
        XCTAssertEqual(files.transfers.items.map(\.state), [.done, .done, .done])
        XCTAssertEqual(try Data(contentsOf: back.appendingPathComponent("big.bin")), big)
        XCTAssertEqual(try String(contentsOf: back.appendingPathComponent("资料 夹/说明.txt"), encoding: .utf8), "第一行\n")
        XCTAssertEqual(try Data(contentsOf: back.appendingPathComponent("资料 夹/empty")).count, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: back.appendingPathComponent("资料 夹/空").path))
        let mode = try FileManager.default.attributesOfItem(atPath: back.appendingPathComponent("资料 夹/说明.txt").path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o755)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: back.path).filter { $0.hasSuffix(".swell") }
        XCTAssertEqual(leftovers, [])

        if let entry = files.entries.first(where: { $0.name == "big 2.bin" }) { await files.rename(entry, to: "改名.bin") }
        XCTAssertTrue(files.entries.contains { $0.name == "改名.bin" })
        await files.open("/root-does-not-exist")
        XCTAssertEqual(files.problem, tr("文件或文件夹不存在"))
        XCTAssertEqual(files.path, RemotePath.join(home, name), "打不开时留在原来的目录")

        await files.goUp()
        let folder = try XCTUnwrap(files.entries.first { $0.name == name })
        await files.delete(folder)
        XCTAssertNil(files.problem)
        XCTAssertFalse(files.entries.contains { $0.name == name })
    }

    func testCancelledDownloadLeavesNothingBehind() async throws {
        let session = try await connect(fixture.server("cancel download"))
        await session.files.openIfNeeded()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // /dev/zero 没有尽头，正好用来测中途取消。
        let endless = RemoteEntry(name: "zero", path: "/dev/zero", attributes: RemoteAttributes(size: 0), isDirectory: false)
        session.files.download([endless], to: folder)
        let item = try XCTUnwrap(session.files.transfers.items.first)
        try await wait("开始传") { (session.files.transfers.items.first?.done ?? 0) > 100_000 }
        session.files.transfers.cancel(item.id)
        try await wait("停下") { session.files.transfers.active.isEmpty }
        XCTAssertEqual(session.files.transfers.items.first?.state, .cancelled)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }
}
