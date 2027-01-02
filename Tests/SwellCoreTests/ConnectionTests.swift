import XCTest

@testable import SwellCore

/// 对着真的 sshd 和代理跑。环境由 scripts/ssh-fixture.sh 准备；没有环境时跳过，CI 上则必须有。
@MainActor
final class ConnectionTests: XCTestCase {
    private struct Fixture {
        let port: Int
        /// 这个端口上的 sshd 不许转发。
        let lockedPort: Int
        /// 连到同一个 sshd，但一来一回要 0.3 秒。
        let slowPort: Int
        let user: String
        let password: String
        let key: String
        let helper: String
        let proxyPort: Int

        static func load() throws -> Fixture {
            let env = ProcessInfo.processInfo.environment
            guard let port = env["SWELL_TEST_PORT"].flatMap(Int.init), let user = env["SWELL_TEST_USER"],
                let password = env["SWELL_TEST_PASSWORD"], let key = env["SWELL_TEST_KEY"], let helper = env["SWELL_HELPER"],
                let proxyPort = env["SWELL_TEST_PROXY_PORT"].flatMap(Int.init),
                let lockedPort = env["SWELL_TEST_LOCKED_PORT"].flatMap(Int.init),
                let slowPort = env["SWELL_TEST_SLOW_PORT"].flatMap(Int.init)
            else {
                if env["CI"] != nil { XCTFail("CI 上应当备好 ssh 环境") }
                throw XCTSkip("没有 ssh 测试环境")
            }
            return Fixture(
                port: port, lockedPort: lockedPort, slowPort: slowPort, user: user, password: password, key: key, helper: helper, proxyPort: proxyPort)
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
        workspace.library.finishSaving()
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

    /// 等这条规则有结论。
    private func outcome(_ session: Session, _ rule: Forward, line: UInt = #line) async throws -> ForwardState {
        try await wait("转发有结论", line: line) { ![.starting, .checking].contains(session.forwards.state(rule.id)) }
        return session.forwards.state(rule.id)
    }

    private func add(_ rule: Forward, to session: Session, line: UInt = #line) async throws -> ForwardState {
        var server = try XCTUnwrap(workspace.library.server(session.id))
        server.forwards.append(rule)
        workspace.library.save(server)
        await session.forwards.open(rule)
        return try await outcome(session, rule, line: line)
    }

    private func local(_ listen: Int, to target: Int? = nil, host: String = "127.0.0.1") -> Forward {
        Forward(kind: .local, listenPort: listen, targetHost: host, targetPort: target ?? fixture.port)
    }

    func testForwards() async throws {
        var server = fixture.server("forwards")
        let saved = local(21001)
        var off = local(21002)
        off.enabled = false
        server.forwards = [saved, off]
        let session = try await connect(server)
        let opened = try await outcome(session, saved)
        XCTAssertEqual(opened, .on(nil))
        XCTAssertEqual(session.forwards.state(off.id), .off)
        XCTAssertEqual(session.forwards.good.map(\.id), [saved.id])
        let first = try await banner(port: 21001)
        XCTAssertTrue(first.hasPrefix("SSH-2.0"), first)

        // 多开终端不会再开一份转发。
        session.newTerminal()
        session.newTerminal()
        await session.forwards.recheck()
        await session.forwards.settle()
        XCTAssertEqual(session.forwards.state(saved.id), .on(nil))

        await session.forwards.close(saved)
        let closed = try await banner(port: 21001)
        XCTAssertEqual(closed, "")

        let reverse = Forward(kind: .remote, listenPort: 21003, targetHost: "127.0.0.1", targetPort: fixture.port)
        let reversed = try await add(reverse, to: session)
        XCTAssertEqual(reversed, .on(nil))
        let second = try await banner(port: 21003)
        XCTAssertTrue(second.hasPrefix("SSH-2.0"), second)

        // 动态转发本身就是一个 SOCKS5 代理，正好拿来当另一台服务器的线路。
        let dynamic = try await add(Forward(kind: .dynamic, listenPort: 21004), to: session)
        XCTAssertEqual(dynamic, .on(nil))
        var through = fixture.server("through")
        through.route = Route(kind: .socks5, host: "127.0.0.1", port: 21004)
        try await connect(through)
    }

    func testBusyLocalPortNamesTheProgram() async throws {
        let session = try await connect(fixture.server("busy"))

        // 测试用的代理是 python 跑的，属于当前用户。
        guard case .failed(.usedByProgram(let python)) = try await add(local(fixture.proxyPort), to: session) else {
            return XCTFail("应当查出是哪个程序")
        }
        XCTAssertTrue(python.name.lowercased().hasPrefix("python"), python.name)
        XCTAssertGreaterThan(python.pid, 1)
        XCTAssertNil(python.command, "别的程序的命令行可能带密码，不该拿来显示")

        // 别处开的 ssh 转发：把它的命令给出来，好认出是哪一个。
        let outside = PipedProcess(LaunchCommand(
            path: "/usr/bin/ssh",
            arguments: [
                "-F", "/dev/null", "-i", fixture.key, "-p", "\(fixture.port)", "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null",
                "-o", "BatchMode=yes", "-N", "-L", "127.0.0.1:21010:127.0.0.1:80", "\(fixture.user)@127.0.0.1",
            ], environment: [:]))
        try outside.start()
        defer { outside.stop() }
        let deadline = Date().addingTimeInterval(15)
        while await LocalPorts.holders(of: 21010).isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(200)) }
        let rule = local(21010)
        guard case .failed(.usedByProgram(let ssh)) = try await add(rule, to: session) else { return XCTFail("应当查出是 ssh") }
        XCTAssertEqual(ssh.name, "ssh")
        XCTAssertTrue(ssh.command?.contains("127.0.0.1:21010:127.0.0.1:80") == true, ssh.command ?? "")

        // 它退出之后，重试就能成。
        outside.stop()
        await outside.waitForExit()
        await session.forwards.retry(rule)
        let recovered = try await outcome(session, rule)
        XCTAssertEqual(recovered, .on(nil))

        // sshd 是 root 的，看得出被占着，看不到是谁。
        let hidden = try await add(local(fixture.port), to: session)
        XCTAssertEqual(hidden, .failed(.usedByHidden))
        let low = try await add(local(81), to: session)
        XCTAssertEqual(low, .failed(.needsAdmin))
        let twice = try await add(local(21010, to: 80), to: session)
        XCTAssertEqual(twice, .failed(.otherRule(destination: "127.0.0.1:\(fixture.port)")))

        XCTAssertEqual(session.phase, .connected, "转发失败不该影响连接")
        XCTAssertEqual(session.forwards.failed.count, 4)
        XCTAssertEqual(session.forwards.good.map(\.id), [rule.id])
    }

    /// 改规则后只动改过的那几条。备注不影响转发。
    func testEditedRulesTakeEffect() async throws {
        var server = fixture.server("edited")
        server.forwards = [local(21041), local(21042)]
        let session = try await connect(server)
        for rule in server.forwards { _ = try await outcome(session, rule) }

        let old = server.forwards
        server.forwards[0].listenPort = 21043
        server.forwards[0].note = "数据库"
        server.forwards.remove(at: 1)
        server.forwards.append(local(21044))
        workspace.library.save(server)
        await session.forwards.apply(replacing: old)
        for rule in server.forwards {
            let state = try await outcome(session, rule)
            XCTAssertEqual(state, .on(nil))
        }
        for (port, isOpen) in [(21041, false), (21042, false), (21043, true), (21044, true)] {
            let text = try await banner(port: port)
            XCTAssertEqual(text.hasPrefix("SSH-2.0"), isOpen, "\(port)")
        }
    }

    func testTwoServersWantTheSamePort() async throws {
        var a = fixture.server("甲")
        var b = fixture.server("乙")
        a.forwards = [local(21011)]
        b.forwards = [local(21011)]
        let first = try await connect(a)
        let opened = try await outcome(first, a.forwards[0])
        XCTAssertEqual(opened, .on(nil))
        let second = try await connect(b)
        let refused = try await outcome(second, b.forwards[0])
        XCTAssertEqual(refused, .failed(.otherServer(id: a.id, rule: a.forwards[0].id, title: "甲")))

        // 改由第二台转发，第一台要说明是谁拿走的。
        await second.forwards.takeOver(b.forwards[0])
        let taken = try await outcome(second, b.forwards[0])
        XCTAssertEqual(taken, .on(nil))
        XCTAssertEqual(first.forwards.state(a.forwards[0].id), .failed(.otherServer(id: b.id, rule: b.forwards[0].id, title: "乙")))
        let text = try await banner(port: 21011)
        XCTAssertTrue(text.hasPrefix("SSH-2.0"), text)

        // 第二台断开，第一台自动接上。
        second.disconnect()
        try await wait("自动接上") { first.forwards.state(a.forwards[0].id) == .on(nil) }

        // 第二台再等着，这回删掉第一台，也要接上。
        second.connect()
        try await wait("重新连上") { second.phase == .connected }
        let waiting = try await outcome(second, b.forwards[0])
        XCTAssertEqual(waiting, .failed(.otherServer(id: a.id, rule: a.forwards[0].id, title: "甲")))
        workspace.removeServer(a.id)
        try await wait("删掉后接上") { second.forwards.state(b.forwards[0].id) == .on(nil) }
    }

    func testOpenPortWithAnUnreachableTargetSaysSo() async throws {
        let session = try await connect(fixture.server("target"))
        let refused = try await add(local(21020, to: 1), to: session)
        XCTAssertEqual(refused, .on(.target(.refused, address: "127.0.0.1:1", fromServer: true)))
        let unknown = try await add(local(21021, to: 80, host: "no-such-host.invalid"), to: session)
        XCTAssertEqual(unknown, .on(.target(.unknownHost, address: "no-such-host.invalid:80", fromServer: true)))
        let back = try await add(Forward(kind: .remote, listenPort: 21022, targetHost: "127.0.0.1", targetPort: 1), to: session)
        XCTAssertEqual(back, .on(.target(.refused, address: "127.0.0.1:1", fromServer: false)))
        XCTAssertEqual(session.forwards.doubtful.count, 3)

        // 目标后来启动了，重试就好。这里用另一条规则当那个“后来启动的程序”。
        let late = local(21023, to: 21024)
        let before = try await add(late, to: session)
        XCTAssertEqual(before, .on(.target(.refused, address: "127.0.0.1:21024", fromServer: true)))
        _ = try await add(local(21024), to: session)
        await session.forwards.retry(late)
        let after = try await outcome(session, late)
        XCTAssertEqual(after, .on(nil))
    }

    func testServerSideReasons() async throws {
        let session = try await connect(fixture.server("remote"))
        func reverse(_ port: Int) -> Forward { Forward(kind: .remote, listenPort: port, targetHost: "127.0.0.1", targetPort: fixture.port) }
        let used = try await add(reverse(fixture.port), to: session)
        XCTAssertEqual(used, .failed(.usedOnServer(program: nil)), "sshd 是 root 的，看不到名字")
        let low = try await add(reverse(81), to: session)
        XCTAssertEqual(low, .failed(.needsRoot))

        // 不许转发的服务器。
        var strict = fixture.server("locked")
        strict.port = fixture.lockedPort
        let locked = try await connect(strict)
        let remote = try await add(reverse(21030), to: locked)
        XCTAssertEqual(remote, .failed(.forbidden))
        let plain = try await add(local(21031), to: locked)
        XCTAssertEqual(plain, .on(.forbidden))
        let socks = try await add(Forward(kind: .dynamic, listenPort: 21032), to: locked)
        XCTAssertEqual(socks, .on(.forbidden))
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
        // 传完会自己刷新一次，可能盖过上面那次，稍等它回来。
        try await wait("大小对上") { files.entries.last?.attributes.size == UInt64(big.count) }

        // 重名时先问；两个都留。
        files.upload([local.appendingPathComponent("big.bin")])
        try await wait("问要不要覆盖") { files.overwrite != nil }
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

    // MARK: 传输快慢和续传

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("swell-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func shell(_ command: String) async throws -> String {
        let result = try await LaunchCommand(path: "/bin/sh", arguments: ["-c", command], environment: ["PATH": "/usr/bin:/bin", "LC_ALL": "C"]).run()
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 在服务器上跑一句，只取 @@ 之间的输出。
    private func ask(_ session: Session, _ command: String) async throws -> String {
        let text = try await remote(session, "export LC_ALL=C; r=$(\(command)); printf '@%s%s@%s\\n' '@' \"$r\" '@'")
        return text.components(separatedBy: "@@").dropFirst().first ?? text
    }

    private func enter(_ session: Session, _ name: String) async throws -> RemoteEntry {
        await session.files.openIfNeeded()
        await session.files.refresh()
        return try XCTUnwrap(session.files.entries.first { $0.name == name })
    }

    private func tidy(_ session: Session, _ name: String) async throws {
        _ = try await remote(session, "chmod -R u+rwx \(name); rm -rf \(name)")
    }

    private func finish(_ session: Session, _ what: String, seconds: Double = 120, line: UInt = #line) async throws -> Double {
        let start = Date()
        try await wait(what, seconds: seconds, line: line) { session.files.transfers.active.isEmpty }
        return Date().timeIntervalSince(start)
    }

    /// 23000 个小文件，一共 170 MB：一个一个传要等很多个来回，必须很多个一起走。
    func testManySmallFiles() async throws {
        let session = try await connect(fixture.server("many"))
        let transfers = session.files.transfers
        let name = "swell-many-\(UUID().uuidString.prefix(8))"
        _ = try await remote(session, "mkdir -p \(name)/a/b && cd \(name)/a && head -c 170200000 /dev/urandom | split -b 7400 -a 4 - f && mv fa* b/ && : > empty && ln -s empty link && ln -s .. up")
        let sum = "cd \(name) && find . -type f | sort | tr '\\n' '\\0' | xargs -0 cat | cksum"
        let theirs = try await ask(session, sum)
        let entry = try await enter(session, name)
        let local = try folder()

        session.files.download([entry], to: local)
        let down = try await finish(session, "下载 23000 个")
        XCTAssertEqual(transfers.items.first?.state, .done)
        print("很多小文件：下载 \(transfers.items.first?.files ?? 0) 个，\(String(format: "%.1f", down)) 秒")
        let copy = local.appendingPathComponent(name)
        // 链接指向的文件下载成了普通文件，是空的，不影响校验。
        let ours = try await shell("cd '\(local.path)' && \(sum)")
        XCTAssertEqual(ours, theirs, "内容要一样")
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.appendingPathComponent("a/up").path), "不跟进指向上级的链接")
        XCTAssertLessThan(down, 60)

        // 同样的请求一个一个发，用来比较。
        let client = try await SFTPClient.open(try XCTUnwrap(session.sftpCommand))
        let sample = try await client.list(entry.path + "/a/b").prefix(300)
        let start = Date()
        for file in sample {
            let handle = try await client.open(file.path, .read)
            _ = try await client.read(handle, at: 0, count: 32768)
            _ = try await client.read(handle, at: 7400, count: 32768)
            try await client.close(handle: handle)
        }
        let each = Date().timeIntervalSince(start) / Double(max(sample.count, 1))
        print("很多小文件：一个一个传，每个 \(String(format: "%.2f", each * 1000)) 毫秒，23000 个约 \(Int(each * 23000)) 秒")
        await client.close()

        let back = name + "-back"
        let renamed = local.appendingPathComponent(back)
        try FileManager.default.moveItem(at: copy, to: renamed)
        session.files.upload([renamed])
        try await wait("开始上传") { transfers.items.first?.direction == .upload }
        let up = try await finish(session, "上传 23000 个")
        XCTAssertEqual(transfers.items.first?.state, .done)
        print("很多小文件：上传 \(transfers.items.first?.files ?? 0) 个，\(String(format: "%.1f", up)) 秒")
        let uploaded = try await ask(session, sum.replacingOccurrences(of: name, with: back))
        XCTAssertEqual(uploaded, theirs)
        try await tidy(session, name)
        try await tidy(session, back)
    }

    /// 慢线路上，小文件也不能一个一个等。
    func testSmallFilesOverASlowLink() async throws {
        var server = fixture.server("slow files")
        server.port = fixture.slowPort
        let session = try await connect(server)
        let name = "swell-few-\(UUID().uuidString.prefix(8))"
        _ = try await remote(session, "mkdir \(name) && cd \(name) && for i in $(seq 500); do echo $i > f$i; done")
        let entry = try await enter(session, name)
        let local = try folder()
        session.files.download([entry], to: local)
        let spent = try await finish(session, "慢线路下载 500 个")
        print("慢线路：500 个小文件 \(String(format: "%.1f", spent)) 秒；一个一个传至少要 \(Int(500 * 4 * 0.3)) 秒")
        XCTAssertEqual(session.files.transfers.items.first?.state, .done)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: local.appendingPathComponent(name).path).count, 500)
        XCTAssertLessThan(spent, 15)
        try await tidy(session, name)
    }

    /// 下载到一半断线：重新连上自动接着传，不从头来。
    func testDownloadResumesAfterDisconnect() async throws {
        var server = fixture.server("resume down")
        server.port = fixture.slowPort
        let session = try await connect(server)
        let transfers = session.files.transfers
        let name = "swell-big-\(UUID().uuidString.prefix(8))"
        let size = 40 << 20
        _ = try await remote(session, "head -c \(size) /dev/urandom > \(name)")
        let entry = try await enter(session, name)
        let theirs = try await ask(session, "cksum < \(name)")
        let local = try folder()
        session.files.download([entry], to: local)
        try await wait("传到一半", seconds: 60) { (transfers.items.first?.done ?? 0) > Int64(size / 4) }
        session.disconnect()
        try await wait("停下") { transfers.items.first?.state == .paused }
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.appendingPathComponent(name).path), "半截的不能用正式名字")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: local.path).count, 1, "留着半截的")

        session.connect()
        try await wait("重新连上") { session.phase == .connected }
        try await wait("接着传完", seconds: 90) { transfers.items.first?.state == .done }
        let moved = try XCTUnwrap(transfers.items.first?.moved)
        print("续传下载：一共 \(size)，第二次只传了 \(moved)")
        XCTAssertLessThan(moved, Int64(size) * 4 / 5)
        let ours = try await shell("cksum < '\(local.appendingPathComponent(name).path)'")
        XCTAssertEqual(ours, theirs)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: local.path), [name])
        try await tidy(session, name)
    }

    /// 上传到一半退出 App：下次打开还记得，点继续就接着传。
    func testUploadResumesAfterQuitting() async throws {
        var server = fixture.server("resume up")
        server.port = fixture.slowPort
        var session = try await connect(server)
        await session.files.openIfNeeded()
        let local = try folder()
        let name = "swell-up-\(UUID().uuidString.prefix(8))"
        let source = local.appendingPathComponent(name)
        let size = 40 << 20
        _ = try await shell("head -c \(size) /dev/urandom > '\(source.path)'")
        session.files.upload([source])
        try await wait("传到一半", seconds: 60) { (session.files.transfers.items.first?.done ?? 0) > Int64(size / 4) }
        try await wait("记下来了") { self.saved.with { $0.unfinished?[server.id]?.count } == 1 }
        workspace.shutDown()
        try await Task.sleep(for: .seconds(1))

        let saved = saved
        workspace = Workspace(
            storage: ConfigStorage(load: { saved.with { $0 } }, save: { new in saved.with { $0 = new } }, setAside: { URL(fileURLWithPath: "/") }),
            helperPath: fixture.helper)
        await workspace.library.load()
        session = workspace.session(server.id)
        let transfers = session.files.transfers
        XCTAssertEqual(transfers.items.map(\.state), [.paused])
        session.connect()
        try await wait("重新连上") { session.phase == .connected }
        XCTAssertEqual(transfers.items.map(\.state), [.paused], "退出之前的由用户决定要不要继续")
        transfers.resume(try XCTUnwrap(transfers.items.first?.id))
        try await wait("接着传完", seconds: 90) { transfers.items.first?.state == .done }
        let moved = try XCTUnwrap(transfers.items.first?.moved)
        print("续传上传：一共 \(size)，第二次只传了 \(moved)")
        XCTAssertLessThan(moved, Int64(size) * 4 / 5)
        let theirs = try await ask(session, "cksum < \(name)")
        let ours = try await shell("cksum < '\(source.path)'")
        XCTAssertEqual(theirs, ours)
        try await wait("不再记着") { self.saved.with { $0.unfinished } == nil }
        try await tidy(session, name)
    }

    /// 暂停文件夹再继续：传好的跳过。取消则不留半截的。
    func testPausingAFolder() async throws {
        var server = fixture.server("pause")
        server.port = fixture.slowPort
        let session = try await connect(server)
        let transfers = session.files.transfers
        let name = "swell-pause-\(UUID().uuidString.prefix(8))"
        _ = try await remote(session, "mkdir \(name) && cd \(name) && for i in $(seq 1500); do echo $i > f$i; done; head -c 20000000 /dev/urandom > big; echo no > secret; chmod 000 secret")
        let entry = try await enter(session, name)
        let local = try folder()
        session.files.download([entry], to: local)
        try await wait("传了一些", seconds: 60) { (transfers.items.first?.files ?? 0) > 200 }
        let id = try XCTUnwrap(transfers.items.first?.id)
        transfers.pause(id)
        try await wait("停下") { transfers.items.first?.state == .paused }
        transfers.resume(id)
        try await wait("传完", seconds: 90) { transfers.items.first?.isActive == false }
        // 一个没权限的文件不该让其它的停下来，但要说出来。
        guard case .failed(let reason) = transfers.items.first?.state else { return XCTFail("\(String(describing: transfers.items.first?.state))") }
        XCTAssertTrue(reason.contains("secret"), reason)
        let copy = local.appendingPathComponent(name)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: copy.path).count, 1501)

        // 已经都有了，再来一遍几乎不用走网络。
        transfers.resume(id)
        try await wait("再来一遍", seconds: 60) { transfers.items.first?.isActive == false }
        XCTAssertEqual(transfers.items.first?.moved, 0)
        try await tidy(session, name)
    }

    /// 慢线路上翻目录：一来一回 0.3 秒，里面有 300 个文件和 30 个链接。
    /// 以前每一步都等上一步，链接一个一个问，这样的目录要三十多个来回。
    func testBrowsingOverASlowLink() async throws {
        var server = fixture.server("slow")
        server.port = fixture.slowPort
        let session = try await connect(server)
        let files = session.files
        let name = "swell-slow-\(UUID().uuidString.prefix(8))"
        _ = try await remote(session, "mkdir -p \(name)/sub \(name)/other && cd \(name) && touch $(seq -f file%g 300) && for i in $(seq 30); do ln -s sub link$i; done")
        await files.openIfNeeded()
        await files.refresh()
        let home = files.path
        let folder = try XCTUnwrap(files.entries.first { $0.name == name })

        func time(_ what: String, _ work: @escaping () async -> Void, until done: () -> Bool) async throws -> Double {
            let start = Date()
            let task = Task { await work() }
            try await wait(what) { done() }
            let spent = Date().timeIntervalSince(start)
            await task.value
            print("慢线路：\(what) \(Int(spent * 1000)) 毫秒，全部做完 \(Int(Date().timeIntervalSince(start) * 1000)) 毫秒")
            return spent
        }

        // 打开一次、读一次，两个来回。
        let first = try await time("第一次打开", { await files.open(folder) }) { files.path == folder.path && files.entries.count == 332 }
        XCTAssertLessThan(first, 1.3)
        XCTAssertEqual(files.entries.filter(\.isDirectory).count, 32, "链接要认出指向文件夹")

        // 看过的马上就有。
        let back = try await time("回上一级", { await files.goUp() }) { files.path == home }
        XCTAssertLessThan(back, 0.2)
        let again = try await time("再进去", { await files.open(folder) }) { files.path == folder.path && files.entries.count == 332 }
        XCTAssertLessThan(again, 0.2)

        // 鼠标停过的，已经提前取好了。
        let sub = try XCTUnwrap(files.entries.first { $0.name == "sub" })
        files.prefetch(sub)
        try await Task.sleep(for: .seconds(1.5))
        let ready = try await time("停过再打开", { await files.open(sub) }) { files.path == sub.path }
        XCTAssertLessThan(ready, 0.2)

        // 没看过的，点了马上写上它的名字。
        await files.goUp()
        let other = try XCTUnwrap(files.entries.first { $0.name == "other" })
        let opening = Task { await files.open(other) }
        try await wait("先写上名字") { files.destination == other.path }
        await opening.value
        XCTAssertNil(files.destination)
        XCTAssertEqual(files.path, other.path)

        // 改过之后不能还给旧的。
        await files.makeFolder("fresh")
        XCTAssertEqual(files.entries.map(\.name), ["fresh"])
        await files.goUp()
        await files.open(other)
        XCTAssertEqual(files.entries.map(\.name), ["fresh"])
        await files.open(home)
        if let entry = files.entries.first(where: { $0.name == name }) { await files.delete(entry) }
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
