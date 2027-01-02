import XCTest

@testable import SwellCore

final class PlanTests: XCTestCase {
    private func plan(_ target: Server, _ all: [Server] = []) throws -> SSHPlan {
        SSHPlan(
            hops: try SSHPlan.hops(to: target, in: all), directory: URL(fileURLWithPath: "/tmp/it's 100%"), helperPath: "/App/swell-helper",
            baseEnvironment: ["PATH": "/bin", "SWELL_LEAK": "1"], askSocket: "/tmp/ask", token: "T")
    }

    func testOurSettingsComeBeforeTheUsersOwn() throws {
        var server = Server(address: "example.com", port: 2222, user: "root")
        server.login = Login(method: .key, keyPath: "~/.ssh/100%key")
        let text = try plan(server).configText(0)
        XCTAssertTrue(text.contains("User root\nPort 2222\n"))
        XCTAssertTrue(text.contains("IdentityFile \"~/.ssh/100%%key\"\nIdentitiesOnly yes"))
        XCTAssertLessThan(text.range(of: "User root")!.lowerBound, text.range(of: "Include ~/.ssh/config")!.lowerBound)
        XCTAssertFalse(text.contains("ProxyCommand"))
    }

    func testBlankUserAndPortAreLeftToSSH() throws {
        let text = try plan(Server(address: "alias")).configText(0)
        XCTAssertFalse(text.contains("User "))
        XCTAssertFalse(text.contains("Port "))
    }

    func testProxyCommandQuotesTheHelperAndKeepsPasswordsOut() throws {
        var server = Server(address: "example.com")
        server.route = Route(kind: .socks5, host: "127.0.0.1", port: 1080, user: "me", password: "secret")
        let plan = try plan(server)
        XCTAssertTrue(plan.configText(0).contains("ProxyCommand '/App/swell-helper' proxy socks5 '127.0.0.1' 1080 login %h %p"))
        XCTAssertFalse(plan.configText(0).contains("secret"))
        XCTAssertFalse("\(plan.master)".contains("secret"))
    }

    func testJumpChainGoesFromTheOutermostHop() throws {
        let first = Server(name: "a", address: "a.example")
        var second = Server(name: "b", address: "b.example")
        second.route = Route(kind: .jump, jumpID: first.id)
        var third = Server(name: "c", address: "c.example")
        third.route = Route(kind: .jump, jumpID: second.id)
        let plan = try plan(third, [first, second, third])
        XCTAssertEqual(plan.hops.map(\.name), ["a", "b", "c"])
        XCTAssertFalse(plan.configText(0).contains("ProxyCommand"))
        // 路径里的单引号和百分号都要活着穿过 shell 和 ssh 两层。
        XCTAssertTrue(plan.configText(2).contains(
            "ProxyCommand env SWELL_HOP=\(second.id.uuidString) /usr/bin/ssh -F '/tmp/it'\\''s 100%%/1.conf' -W '[%h]:%p' -- 'b.example'"))
    }

    func testBrokenJumpChainsAreRefused() {
        var a = Server(name: "a", address: "a")
        var b = Server(name: "b", address: "b")
        a.route = Route(kind: .jump, jumpID: b.id)
        XCTAssertThrowsError(try SSHPlan.hops(to: a, in: [a]))
        b.route = Route(kind: .jump, jumpID: a.id)
        XCTAssertThrowsError(try SSHPlan.hops(to: a, in: [a, b]))
    }

    func testChannelsNeverAuthenticateOnTheirOwn() throws {
        let plan = try plan(Server(address: "example.com"))
        for command in [plan.shell, plan.sftp, plan.exec("true")] {
            XCTAssertTrue(command.arguments.contains("ProxyCommand=false"))
            XCTAssertNil(command.environment["SSH_ASKPASS"])
            XCTAssertNil(command.environment["SWELL_LEAK"])
        }
    }

    func testForwardArgumentsStayOnLoopback() {
        XCTAssertEqual(Forward(listenPort: 8080, targetHost: "db", targetPort: 5432).sshArguments, ["-L", "127.0.0.1:8080:db:5432"])
        XCTAssertEqual(Forward(listenPort: 8080, targetHost: "::1", targetPort: 80).sshArguments, ["-L", "127.0.0.1:8080:[::1]:80"])
        XCTAssertEqual(Forward(kind: .dynamic, listenPort: 1080).sshArguments, ["-D", "127.0.0.1:1080"])
    }
}

final class ServerTests: XCTestCase {
    func testValuesThatCouldInjectOptionsAreRefused() {
        for address in ["-oProxyCommand=x", "a b", "a\nProxyCommand x", "a'b", "$(x)", ""] {
            XCTAssertFalse(Server(address: address).problems.isEmpty, address)
        }
        for address in ["example.com", "192.168.1.1", "2001:db8::1", "my_host-1"] {
            XCTAssertTrue(Server(address: address).problems.isEmpty, address)
        }
    }

    func testRouteAndForwardProblems() {
        var server = Server(address: "a")
        server.route = Route(kind: .http, host: "p", port: nil)
        XCTAssertEqual(server.problems.count, 1)
        server.route = Route(kind: .jump, jumpID: server.id)
        XCTAssertEqual(server.problems.count, 1)
        XCTAssertFalse(Forward(listenPort: 70000, targetPort: 1).problems.isEmpty)
        XCTAssertTrue(Forward(kind: .dynamic, listenPort: 1080).problems.isEmpty)
    }
}

final class TintTests: XCTestCase {
    func testNewServersGetUnusedColors() {
        var servers: [Server] = []
        for _ in Tint.allCases { servers.append(Server(address: "a", tint: Tint.suggestion(for: servers))) }
        XCTAssertEqual(Set(servers.map(\.water)).count, Tint.allCases.count)
    }

    /// 0.1.0 存下的配置没有颜色和终端底色，必须照样打得开。
    func testOldConfigStillLoads() throws {
        let old = #"{"servers":[{"id":"E3E9FE69-8DCD-48A7-8124-B9DA058CEFF6","name":"n","address":"a","user":"","login":{"method":"automatic","password":"","keyPath":"","passphrase":""},"route":{"kind":"direct","host":"","user":"","password":""},"forwards":[]}],"fontSize":14}"#
        let config = try JSONDecoder().decode(SwellConfig.self, from: Data(old.utf8))
        XCTAssertNil(config.servers[0].tint)
        XCTAssertEqual(config.servers[0].water, .moss, "没选颜色时按编号固定分一种")
        XCTAssertNil(config.folders)
        XCTAssertNil(config.preferences)
    }
}

final class PromptTests: XCTestCase {
    func testHostKey() {
        let prompt = """
            The authenticity of host '[127.0.0.1]:2222 ([127.0.0.1]:2222)' can't be established.
            ED25519 key fingerprint is SHA256:abcDEF123+/=.
            This key is not known by any other names.
            Are you sure you want to continue connecting (yes/no/[fingerprint])?
            """
        XCTAssertEqual(AskPrompt(prompt), .hostKey(algorithm: "ED25519", fingerprint: "SHA256:abcDEF123+/="))
        XCTAssertEqual(
            AskPrompt(prompt.replacingOccurrences(of: "fingerprint is ", with: "fingerprint is: ")),
            .hostKey(algorithm: "ED25519", fingerprint: "SHA256:abcDEF123+/="))
    }

    func testSecrets() {
        XCTAssertEqual(AskPrompt("root@example.com's password: "), .password)
        XCTAssertEqual(AskPrompt("(root@example.com) Password: "), .password)
        XCTAssertEqual(AskPrompt("Enter passphrase for key '/Users/me/.ssh/id_ed25519': "), .passphrase)
        XCTAssertEqual(AskPrompt("(root@example.com) Verification code: "), .other("(root@example.com) Verification code:"))
        XCTAssertEqual(AskPrompt("One-time password (OATH) for `me': "), .other("One-time password (OATH) for `me':"))
    }

    func testFailuresFromTheHelperKeepTheirArguments() {
        let line = SocketError("找不到代理服务器 {0}", "proxy.example").line
        let failure = SSHFailure.explain("\(line)\nConnection closed by UNKNOWN port 65535\n")
        XCTAssertTrue(failure.message.contains("proxy.example"))
        XCTAssertFalse(failure.isGeneric)
        XCTAssertTrue(SSHFailure.explain("something odd").isGeneric)
    }
}

final class HealthTests: XCTestCase {
    private func frame(_ text: String, time: Double) -> HealthFrame {
        var parser = HealthFrameParser()
        for event in parser.feed(Data("@pong\n\(text)\n@end\n".utf8)) {
            if case .frame(var frame) = event {
                frame.time = time
                return frame
            }
        }
        fatalError("没有得到一帧")
    }

    private func linux(cpu: String, received: Int, sent: Int, time: Double) -> HealthFrame {
        frame(
            """
            @cpu
            cpu  \(cpu)
            @mem
            MemTotal:        8000000 kB
            MemFree:          500000 kB
            MemAvailable:    2000000 kB
            @load
            1.25 0.80 0.60 2/345 6789
            @uptime
            93784.12 180000.00
            @net
            Inter-|   Receive                                                |  Transmit
             face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets
                lo: 999999999 1 0 0 0 0 0 0 999999999 1 0 0 0 0 0 0
              eth0: \(received) 1 0 0 0 0 0 0 \(sent) 1 0 0 0 0 0 0
            docker0: 5555555 1 0 0 0 0 0 0 5555555 1 0 0 0 0 0 0
            @cores
            4
            @disk
            /dev/sda1 100000 90000 6000 94% /
            """, time: time)
    }

    func testLinuxSample() throws {
        let before = linux(cpu: "100 0 100 800 0 0 0 0 0 0", received: 1000, sent: 500, time: 10)
        let after = linux(cpu: "130 0 130 860 10 0 0 0 0 0", received: 21000, sent: 4500, time: 12)
        XCTAssertNil(HealthSample(before, previous: nil).cpu)
        let sample = HealthSample(after, previous: before)
        XCTAssertEqual(try XCTUnwrap(sample.cpu), 60.0 / 130.0, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(sample.memory), 0.75, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(sample.disk), 0.9375, accuracy: 0.0001)
        XCTAssertEqual(sample.load, 1.25)
        XCTAssertEqual(sample.cores, 4)
        XCTAssertEqual(sample.uptime, 93784.12)
        XCTAssertEqual(sample.received, 10000)
        XCTAssertEqual(sample.sent, 2000)
        XCTAssertEqual(sample.level, .busy)
        XCTAssertEqual(sample.concern, .disk)
    }

    func testMacSample() throws {
        let sample = HealthSample(
            frame(
                """
                @pscpu
                 %CPU
                 80.0
                 120.0
                @memsize
                17179869184
                @vmstat
                Mach Virtual Memory Statistics: (page size of 16384 bytes)
                Pages free:                               10000.
                Pages wired down:                        100000.
                Anonymous pages:                         300000.
                Pages occupied by compressor:            124288.
                @load
                { 2.50 2.00 1.50 }
                @boot
                { sec = 1700000000, usec = 0 } Tue Nov 14 22:13:20 2023
                1700003600
                @cores
                8
                @disk
                /dev/disk3s1s1 1000 200 800 20% /
                """, time: 1), previous: nil)
        XCTAssertEqual(try XCTUnwrap(sample.cpu), 0.25, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(sample.memory), 0.5, accuracy: 0.0001)
        XCTAssertEqual(sample.load, 2.5)
        XCTAssertEqual(sample.uptime, 3600)
        XCTAssertEqual(try XCTUnwrap(sample.disk), 0.2, accuracy: 0.0001)
        XCTAssertNil(sample.concern)
    }

    func testFramesSplitAcrossChunks() {
        var parser = HealthFrameParser()
        var frames = 0
        for byte in Data("noise from .bashrc\n@pong\n@load\n1 2 3\n@end\n@pong\n@end\n".utf8) {
            for event in parser.feed(Data([byte])) { if case .frame = event { frames += 1 } }
        }
        XCTAssertEqual(frames, 2)
    }

    func testProbeCanBeSingleQuoted() { XCTAssertFalse(HealthProbe.script.contains("'")) }
}

final class SFTPPacketTests: XCTestCase {
    func testAttributesWithEveryField() throws {
        var writer = SFTPWriter()
        writer.uint32(0x8000_000F)
        writer.uint64(5_000_000_000)
        writer.uint32(501)
        writer.uint32(20)
        writer.uint32(0o100644)
        writer.uint32(1)
        writer.uint32(1_700_000_000)
        writer.uint32(1)
        writer.string("x@y")
        writer.string("z")
        var reader = SFTPReader(writer.data)
        let attributes = try reader.attributes()
        XCTAssertEqual(attributes.size, 5_000_000_000)
        XCTAssertTrue(attributes.isRegularFile)
        XCTAssertEqual(attributes.modified, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(reader.remaining, 0)
    }

    func testTruncatedPacketsThrow() {
        var reader = SFTPReader(Data([0, 0, 0, 9, 1]))
        XCTAssertThrowsError(try reader.bytes())
    }

    func testPaths() {
        XCTAssertEqual(RemotePath.join("/", "a"), "/a")
        XCTAssertEqual(RemotePath.join("/a", "b"), "/a/b")
        XCTAssertEqual(RemotePath.parent("/a/b"), "/a")
        XCTAssertEqual(RemotePath.parent("/a"), "/")
        XCTAssertEqual(RemotePath.name("/a/b"), "b")
    }

    @MainActor func testFreeNames() {
        XCTAssertEqual(FileBrowser.free("a.txt") { _ in false }, "a.txt")
        XCTAssertEqual(FileBrowser.free("a.txt") { ["a.txt", "a 2.txt"].contains($0) }, "a 3.txt")
        XCTAssertEqual(FileBrowser.free(".env") { $0 == ".env" }, ".env 2")
        XCTAssertEqual(FileBrowser.free("folder") { $0 == "folder" }, "folder 2")
    }
}

#if canImport(CryptoKit)
final class VaultTests: XCTestCase {
    private final class MemoryKeys: KeyStore, @unchecked Sendable {
        var key: Data?
        func read() throws -> Data? { key }
        func create() throws -> Data {
            key = Data((0..<32).map { _ in UInt8.random(in: 0...255) })
            return key!
        }
    }

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    private func config() -> SwellConfig {
        var config = SwellConfig()
        var server = Server(name: "prod", address: "secret-host.example", user: "root")
        server.login = Login(method: .password, password: "hunter2-密码")
        config.servers = [server]
        return config
    }

    func testRoundTripIsEncryptedAndPrivate() throws {
        let vault = Vault(url: folder.appendingPathComponent("config.vault"), keys: MemoryKeys())
        XCTAssertEqual(try vault.load(), SwellConfig())
        let config = config()
        try vault.save(config)
        XCTAssertEqual(try vault.load(), config)
        let text = try String(contentsOf: vault.url, encoding: .utf8)
        for secret in ["hunter2", "secret-host", "prod"] { XCTAssertFalse(text.contains(secret)) }
        let mode = try FileManager.default.attributesOfItem(atPath: vault.url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    @MainActor func testWrongKeyLocksInsteadOfOverwriting() async throws {
        let url = folder.appendingPathComponent("config.vault")
        try Vault(url: url, keys: MemoryKeys()).save(config())
        let original = try Data(contentsOf: url)

        let library = ServerLibrary(storage: ConfigStorage(vault: Vault(url: url, keys: MemoryKeys())))
        await library.load()
        guard case .locked = library.state else { return XCTFail("应当锁住") }
        library.save(Server(address: "new"))
        XCTAssertEqual(try Data(contentsOf: url), original)

        await library.startOver()
        XCTAssertEqual(library.state, .ready)
        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(try kept.map { try Data(contentsOf: $0) }, [original])
    }
}
#endif

final class ForwardDiagnosisTests: XCTestCase {
    func testLocalHolders() {
        let holders = LocalPorts.parse("""
            812|/Applications/Foo Bar.app/Contents/MacOS/Foo Bar|/Applications/Foo Bar.app/Contents/MacOS/Foo Bar --token=secret
            90|ssh|ssh -N -L 1:b|c:2 host
            坏的一行
            """)
        XCTAssertEqual(holders, [
            PortHolder(name: "Foo Bar", pid: 812, command: nil), PortHolder(name: "ssh", pid: 90, command: "ssh -N -L 1:b|c:2 host"),
        ])
    }

    func testRemoteListings() {
        let ss = """
            State  Recv-Q Send-Q Local Address:Port Peer Address:PortProcess
            LISTEN 0      128        127.0.0.1:8080      0.0.0.0:*    users:(("nginx",pid=71,fd=6))
            LISTEN 0      128             [::]:22           [::]:*
            """
        XCTAssertEqual(RemotePorts.holder(of: 8080, in: ss), .init(name: "nginx"))
        XCTAssertEqual(RemotePorts.holder(of: 22, in: ss), .init(name: nil))
        XCTAssertNil(RemotePorts.holder(of: 80, in: ss), "80 不是 8080")

        let netstat = """
            Proto Recv-Q Send-Q Local Address  Foreign Address  State   PID/Program name
            tcp        0      0 0.0.0.0:3306   0.0.0.0:*        LISTEN  1044/mysqld
            tcp        0      0 0.0.0.0:25     0.0.0.0:*        LISTEN  -
            """
        XCTAssertEqual(RemotePorts.holder(of: 3306, in: netstat), .init(name: "mysqld"))
        XCTAssertEqual(RemotePorts.holder(of: 25, in: netstat), .init(name: nil))

        let mac = """
            tcp4       0      0  127.0.0.1.631          *.*                    LISTEN
            tcp4       0      0  10.0.0.2.50022         1.2.3.4.443            ESTABLISHED
            """
        XCTAssertEqual(RemotePorts.holder(of: 631, in: mac), .init(name: nil))
        XCTAssertNil(RemotePorts.holder(of: 443, in: mac))
    }

    func testTroubles() {
        XCTAssertEqual(TargetCheck.trouble("Connection refused"), .refused)
        XCTAssertEqual(TargetCheck.trouble("Operation timed out"), .silent)
        XCTAssertEqual(TargetCheck.trouble("No route to host"), .silent)
        XCTAssertEqual(TargetCheck.trouble("Name or service not known"), .unknownHost)
        XCTAssertEqual(TargetCheck.trouble("nodename nor servname provided, or not known"), .unknownHost)
        XCTAssertEqual(TargetCheck.trouble("odd"), .other("odd"))
    }

    /// 转发目标连不上的记录，不能当成连接断开的原因。
    func testForwardNoiseIsNotADisconnectReason() {
        XCTAssertTrue(SSHFailure.explain("channel 3: open failed: connect failed: Connection refused\n").isGeneric)
        XCTAssertTrue(SSHFailure.explain("bind [127.0.0.1]:22: Permission denied\n").isGeneric)
    }
}

final class PreferencesTests: XCTestCase {
    func testDefaults() {
        let options = Preferences()
        XCTAssertFalse(options.showsAddress)
        XCTAssertFalse(options.blinksCursor)
        XCTAssertEqual(options.theme, "mac")
        XCTAssertTrue(options.hoversAddress && options.rightClickCopies && options.autoHidesPanels && options.animates)
        XCTAssertEqual(options.look, .system)
        XCTAssertEqual(options.terminalLook, .app)
    }

    /// 缺的、看不懂的用默认值，不能让整份配置打不开。
    func testUnknownValuesFallBack() throws {
        let text = #"{"look":"sepia","showsAddress":true,"autoHidesPanels":false,"future":1}"#
        let options = try JSONDecoder().decode(Preferences.self, from: Data(text.utf8))
        XCTAssertEqual(options.look, .system)
        XCTAssertTrue(options.showsAddress)
        XCTAssertFalse(options.autoHidesPanels)
        XCTAssertTrue(options.rightClickCopies)
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(options)), options)
    }

    /// 有主题之前就在用的人，升级后界面不能自己变样；新用户用默认的。
    @MainActor
    func testOldUsersKeepTheirLook() async throws {
        let before = try JSONDecoder().decode(Preferences.self, from: Data(#"{"look":"dark"}"#.utf8))
        XCTAssertEqual(before.theme, "stream")
        XCTAssertTrue(before.animates, "没有这个选项的旧配置，动画照常播")

        for (servers, theme) in [([Server(address: "a")], "stream"), ([], "mac")] {
            let config = Locked(SwellConfig())
            config.with { $0.servers = servers }
            let library = ServerLibrary(storage: ConfigStorage(load: { config.with { $0 } }, save: { _ in }, setAside: { URL(fileURLWithPath: "/") }))
            await library.load()
            XCTAssertEqual(library.preferences.theme, theme)
        }
    }

    func testDefaultKeyIsOneThatExists() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".ssh"), withIntermediateDirectories: true)
        XCTAssertNil(Login.defaultKeyPath(home: home))
        try Data().write(to: home.appendingPathComponent(".ssh/id_rsa"))
        XCTAssertEqual(Login.defaultKeyPath(home: home), "~/.ssh/id_rsa")
        try Data().write(to: home.appendingPathComponent(".ssh/id_ed25519"))
        XCTAssertEqual(Login.defaultKeyPath(home: home), "~/.ssh/id_ed25519")
    }
}

@MainActor
final class FolderTests: XCTestCase {
    private var library: ServerLibrary!
    private let saved = Locked(SwellConfig())

    override func setUp() async throws {
        let saved = saved
        library = ServerLibrary(storage: ConfigStorage(
            load: { saved.with { $0 } }, save: { new in saved.with { $0 = new } }, setAside: { URL(fileURLWithPath: "/") }))
        await library.load()
    }

    private func outline() -> [String] {
        library.outline.map { row in
            let name = switch row {
            case .folder(let folder, _): "[\(folder.name)]"
            case .server(let server, _): server.title
            }
            return String(repeating: "-", count: row.depth) + name
        }
    }

    func testTree() async throws {
        let company = Folder(name: "公司")
        let production = Folder(name: "生产", parentID: company.id)
        library.save(company)
        library.save(production)
        for (name, folder) in [("家里", nil), ("网关", company.id), ("数据库", production.id), ("缓存", production.id)] as [(String, UUID?)] {
            library.save(Server(name: name, address: "\(name).example", folderID: folder))
        }
        XCTAssertEqual(outline(), ["[公司]", "-[生产]", "--数据库", "--缓存", "-网关", "家里"])
        XCTAssertEqual(library.path(of: production.id), "公司 / 生产")
        XCTAssertEqual(library.allServers(in: company.id).count, 3)

        // 只在同一个文件夹里换位置。
        let cache = try XCTUnwrap(library.servers.first { $0.name == "缓存" })
        library.move(cache.id, by: -1)
        XCTAssertEqual(outline(), ["[公司]", "-[生产]", "--缓存", "--数据库", "-网关", "家里"])
        library.move(cache.id, by: -1)
        XCTAssertEqual(outline()[2], "--缓存")

        // 不能放进自己里面，否则整棵都看不见了。
        XCTAssertFalse(library.canMove(company.id, into: production.id))
        library.move(company.id, into: production.id)
        XCTAssertEqual(outline().first, "[公司]")

        XCTAssertEqual(library.search("生产 缓").map(\.name), ["缓存"])
        XCTAssertEqual(library.search("网关.EXAMPLE").map(\.name), ["网关"])

        var folded = try XCTUnwrap(library.folder(production.id))
        folded.isCollapsed = true
        library.save(folded)
        XCTAssertEqual(outline(), ["[公司]", "-[生产]", "-网关", "家里"])

        // 删文件夹不删服务器。
        library.removeFolder(production.id)
        XCTAssertEqual(outline(), ["[公司]", "-网关", "-缓存", "-数据库", "家里"])
        library.move(cache.id, into: nil)
        library.finishSaving()

        let again = ServerLibrary(storage: ConfigStorage(load: { [saved] in saved.with { $0 } }, save: { _ in }, setAside: { URL(fileURLWithPath: "/") }))
        await again.load()
        XCTAssertEqual(again.outline, library.outline, "存下来再读要一样")
    }

    /// 写盘慢的时候，改动不能等它；连着改很多次，最后存下的是最后一次的。
    func testSavingDoesNotBlock() async {
        let saved = Locked(SwellConfig()), times = Locked(0)
        let slow = ServerLibrary(storage: ConfigStorage(
            load: { SwellConfig() },
            save: { new in
                Thread.sleep(forTimeInterval: 0.1)
                saved.with { $0 = new }
                times.with { $0 += 1 }
            }, setAside: { URL(fileURLWithPath: "/") }))
        await slow.load()
        let began = Date()
        for size in 10...28 { slow.setFontSize(Double(size)) }
        XCTAssertLessThan(Date().timeIntervalSince(began), 0.1)
        slow.finishSaving()
        XCTAssertEqual(saved.with { $0.fontSize }, 28)
        XCTAssertLessThanOrEqual(times.with { $0 }, 3)
        let before = times.with { $0 }
        slow.setFontSize(28)
        slow.finishSaving()
        XCTAssertEqual(times.with { $0 }, before, "内容没变就不写")
    }

    /// 所在的文件夹不见了，服务器要回到最外层，不能跟着消失。
    func testMissingFolder() {
        library.save(Server(name: "a", address: "a", folderID: UUID()))
        XCTAssertEqual(outline(), ["a"])
    }
}

final class TransferTests: XCTestCase {
    /// 一次拖进来很多文件，不能每传完一个就把整份清单重写一遍：开始记一次，结束记一次。
    @MainActor
    func testManyFilesAreRecordedOnlyTwice() async throws {
        let records = Locked([Int]())
        let queue = TransferQueue(
            client: {
                try await Task.sleep(for: .milliseconds(20))
                throw SFTPError.local("不用真的传")
            }, record: { tickets in records.with { $0.append(tickets.count) } })
        for index in 0..<100 { queue.upload(URL(fileURLWithPath: "/nowhere/\(index)"), to: "/\(index)") {} }
        while !queue.active.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertLessThanOrEqual(records.with { $0.count }, 2)
        XCTAssertGreaterThanOrEqual(records.with { $0.count }, 1)
    }

    /// 不能把服务器的磁盘写满。
    func testKeepsRoomOnTheServer() {
        let gb = Int64(1) << 30
        XCTAssertNoThrow(try FileCopier.checkRoom(for: 10 * gb, free: 12 * gb, capacity: 100 * gb))
        XCTAssertThrowsError(try FileCopier.checkRoom(for: 10 * gb, free: 10 * gb + 5, capacity: 100 * gb), "要留出 1 GB")
        XCTAssertThrowsError(try FileCopier.checkRoom(for: 10 * gb, free: 3 * gb, capacity: 100 * gb))
        XCTAssertNoThrow(try FileCopier.checkRoom(for: 900 << 20, free: gb, capacity: 2 * gb), "小磁盘只留 5%")
        XCTAssertNoThrow(try FileCopier.checkRoom(for: 1 << 20, free: 2 << 20, capacity: 100 * gb), "小文件放得下就行")
        XCTAssertThrowsError(try FileCopier.checkRoom(for: 1 << 20, free: 0, capacity: 100 * gb))
    }

    func testGateLimits() async {
        let gate = Gate(2)
        await gate.enter()
        await gate.enter()
        let full = await gate.tryEnter()
        XCTAssertFalse(full)
        let waiter = Task { await gate.enter() }
        await gate.leave()
        await waiter.value
        await gate.leave(2)
        let open = await gate.tryEnter()
        XCTAssertTrue(open)
    }
}
