import XCTest

/// 在真的 macOS 上启动真的 App，连真的 sshd，把主要流程走一遍并截图。
final class SwellUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var app: XCUIApplication!
    /// 同一次运行里各个用例共用一份配置，第二次启动时能验证“存下来了、解得开”。
    private static let configFolder = NSTemporaryDirectory() + "swell-config-\(UUID().uuidString)"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(language: String, dark: Bool = false) {
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-ApplePersistenceIgnoreState", "YES"]
        if dark { app.launchArguments += ["-AppleInterfaceStyle", "Dark"] }
        app.launchEnvironment["SWELL_CONFIG_DIR"] = Self.configFolder
        app.launch()
        app.activate()
    }

    private func shoot(_ name: String) {
        // 等弹簧停稳再拍。
        Thread.sleep(forTimeInterval: 1.2)
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    @discardableResult
    private func wait(_ id: String, _ seconds: TimeInterval = 15, line: UInt = #line) -> XCUIElement {
        let found = element(id)
        if !found.waitForExistence(timeout: seconds) {
            shoot("failure-\(id)")
            XCTFail("界面上没有 \(id)\n\(app.debugDescription)", line: line)
        }
        return found
    }

    private func fill(_ id: String, _ text: String, line: UInt = #line) {
        let field = wait(id, line: line)
        field.click()
        field.typeText(text)
    }

    private func connectAndTrust() {
        wait("connect").click()
        // 第一次连接会问指纹；已经信任过就不会问。
        let trust = element("trust")
        if trust.waitForExistence(timeout: 6) {
            shoot("03-host-key")
            trust.click()
        }
        wait("bar.files", 30)
    }

    /// 用例按名字顺序跑：1 建服务器并走完主流程，2 换语言和深色后重新打开。
    func test1MainFlow() throws {
        launch(language: "zh-Hans")
        wait("empty.new")
        shoot("01-empty")
        element("empty.new").click()

        fill("address", "127.0.0.1")
        fill("port", env["SWELL_TEST_PORT"] ?? "2222")
        fill("user", env["SWELL_TEST_USER"] ?? "swelltest")
        fill("name", "山涧")
        app.buttons["密码"].firstMatch.click()
        fill("password", env["SWELL_TEST_PASSWORD"] ?? "")
        shoot("02-editor")
        wait("save").click()

        connectAndTrust()
        wait("terminal")
        Thread.sleep(forTimeInterval: 3)
        app.typeText("cd; mkdir -p 溪流 && touch from-terminal.txt; for i in 31 32 33 34 35 36; do printf \"\\033[${i}m溪水 $i \"; done; echo; ls -la\n")
        shoot("04-terminal")

        // 文件：终端里建的文件看得到，能新建文件夹、能下载。
        wait("bar.files").click()
        wait("file.from-terminal.txt")
        wait("file.溪流")
        shoot("05-files")
        wait("file.from-terminal.txt").click()
        wait("files.download").click()
        wait("transfer.note.from-terminal.txt")
        shoot("06-transfer")

        // 端口转发：加一条，确认开着，再关掉。
        wait("bar.forwards").click()
        fill("forward.listen", "23456")
        fill("forward.target", env["SWELL_TEST_PORT"] ?? "2222")
        wait("forward.add").click()
        let toggle = wait("forward.23456")
        XCTAssertTrue(waitFor(toggle, value: "1"))
        shoot("07-forwards")
        toggle.click()
        XCTAssertTrue(waitFor(toggle, value: "0"))
        toggle.click()

        // 健康
        wait("bar.health").click()
        wait("health.level", 20)
        Thread.sleep(forTimeInterval: 8)
        shoot("08-health")
        wait("panel.close").click()

        // 第二个终端
        wait("bar.newTerminal").click()
        Thread.sleep(forTimeInterval: 2)
        app.typeText("echo second; exit\n")
        shoot("09-second-terminal-closing")
        app.terminate()
    }

    func test2ReopenInEnglishAndDark() throws {
        launch(language: "en", dark: true)
        // 配置解得开，密码和转发规则都在，不再问任何问题。
        wait("connect")
        shoot("10-saved-dark")
        wait("connect").click()
        wait("bar.files", 30)
        XCTAssertFalse(element("trust").exists)
        XCTAssertFalse(element("secret").exists)
        Thread.sleep(forTimeInterval: 4)
        app.typeText("ls -la; uname -a\n")
        shoot("11-dark-terminal")
        wait("bar.forwards").click()
        XCTAssertTrue(waitFor(wait("forward.23456"), value: "1"), "存下来的规则应当自动打开")
        shoot("12-dark-forwards")
        wait("bar.files").click()
        wait("file.from-terminal.txt")
        shoot("13-dark-files")
        app.typeKey(",", modifierFlags: .command)
        wait("language")
        let settings = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        settings.name = "14-settings"
        settings.lifetime = .keepAlways
        add(settings)
        app.terminate()
    }

    private func waitFor(_ element: XCUIElement, value: String) -> Bool {
        let predicate = NSPredicate(format: "value == %@", value)
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)], timeout: 10) == .completed
    }
}
