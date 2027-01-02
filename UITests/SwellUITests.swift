import AppKit
import XCTest

/// 在真的 macOS 上启动真的 App，连真的 sshd，把主要流程走一遍并截图。
final class SwellUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var app: XCUIApplication!
    /// 几个用例共用一份配置，后面的用例就能验证“存下来了、解得开”。
    private var configFolder: String { env["SWELL_CONFIG_DIR"] ?? NSTemporaryDirectory() + "swell-config" }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(language: String) {
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["SWELL_CONFIG_DIR"] = configFolder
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

    /// 用粘贴而不是逐字输入：测试框架模拟汉字按键的方式和真的输入法不一样，会把命令打乱。
    private func paste(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        app.typeKey("v", modifierFlags: .command)
    }

    /// 分段选择里的一格：系统的是单选按钮，别的主题画的是按钮。
    private func segment(_ title: String) -> XCUIElement {
        let radio = app.radioButtons[title].firstMatch
        return radio.exists ? radio : app.buttons[title].firstMatch
    }

    /// 在设置里换主题，然后关掉设置。
    private func pick(_ theme: String) {
        app.typeKey(",", modifierFlags: .command)
        // 设置会记住上次停在哪一页。
        XCTAssertTrue(app.buttons["主题"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["主题"].firstMatch.click()
        wait("theme.\(theme)").click()
        Thread.sleep(forTimeInterval: 1.2)
        closeSettings()
    }

    private func closeSettings() {
        // 设置窗口没有最小化按钮，靠标识找它自己的关闭按钮。
        for window in app.windows.allElementsBoundByIndex where window.descendants(matching: .any).matching(identifier: "theme.mac").firstMatch.exists {
            window.buttons[XCUIIdentifierCloseWindow].firstMatch.click()
            return
        }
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

    /// CI 按编号逐个跑，中间会切换系统设置：1 主流程，2 深色和英文，3 动画，4 和访达互拖，5 两台服务器抢同一个端口，6 文件夹、预先配好的转发、右键复制、选项，7 空闲开销，8 三个主题，9 反复点击的开销。除了 7 到 9，都用新用户默认的“原生”主题。
    func test1MainFlow() throws {
        launch(language: "zh-Hans")
        wait("empty.new")
        shoot("01-empty")
        element("empty.new").click()

        fill("address", "127.0.0.1")
        fill("port", env["SWELL_TEST_PORT"] ?? "2222")
        fill("user", env["SWELL_TEST_USER"] ?? "swelltest")
        fill("name", "山涧")
        segment("密码").click()
        fill("password", env["SWELL_TEST_PASSWORD"] ?? "")
        shoot("02-editor")
        wait("save").click()

        connectAndTrust()
        wait("terminal")
        Thread.sleep(forTimeInterval: 3)
        paste("cd; mkdir -p 溪流 && touch from-terminal.txt; for i in 31 32 33 34 35 36; do printf \"\\033[${i}m溪水 $i \"; done; echo; ls -la")
        app.typeKey(.return, modifierFlags: [])
        Thread.sleep(forTimeInterval: 2)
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
        // 全关掉后，上面那行总数会收走，这一行跟着往上滑；等它停稳再点，不然会点空。
        XCTAssertTrue(waitFor(label: "关着", "forward.status.23456"))
        Thread.sleep(forTimeInterval: 1)
        toggle.click()
        XCTAssertTrue(waitFor(toggle, value: "1"), "应当重新打开")
        XCTAssertTrue(waitFor(label: "通了", "forward.status.23456"))

        // 一条端口被别的程序占着（测试用的代理），一条目标没开：都要当场说明原因。
        let taken = env["SWELL_TEST_PROXY_PORT"] ?? "0"
        for (listen, target) in [(taken, "80"), ("23457", "1")] {
            wait("forward.new").click()
            fill("forward.listen", listen)
            fill("forward.target", target)
            wait("forward.add").click()
            wait("forward.reason.\(listen)")
            XCTAssertTrue(element("forward.listen").waitForNonExistence(timeout: 5), "加完要收起表单")
        }
        XCTAssertTrue(waitFor(label: "没有转发", "forward.status.\(taken)"))
        XCTAssertTrue(waitFor(label: "用不了", "forward.status.23457"))
        shoot("07b-forward-problems")
        wait("panel.close").click()
        XCTAssertTrue(element("bar.forwards").label.contains("1 条没转发"), element("bar.forwards").label)
        shoot("07c-bar")

        // 健康
        wait("bar.health").click()
        wait("health.level", 20)
        Thread.sleep(forTimeInterval: 8)
        shoot("08-health")
        wait("panel.close").click()

        // 第二个终端
        wait("bar.newTerminal").click()
        Thread.sleep(forTimeInterval: 2)
        app.typeText("echo second\n")
        shoot("09-two-terminals")
        wait("bar.forwards").click()
        wait("forwards.shared")
        shoot("09b-shared-forwards")
        wait("panel.close").click()
        Thread.sleep(forTimeInterval: 1)
        app.typeText("exit\n")
        XCTAssertTrue(element("bar.terminal.2").waitForNonExistence(timeout: 10), "exit 之后那一页应当自己关掉")
        app.terminate()
    }

    func test2ReopenInEnglish() throws {
        launch(language: "en")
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
        wait("forward.23456")
        XCTAssertTrue(waitFor(label: "Working", "forward.status.23456"), "存下来的规则应当自动打开")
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

        // 换语言立即生效，不用重启。
        element("language").click()
        app.menuItems["繁體中文"].firstMatch.click()
        let deadline = Date().addingTimeInterval(5)
        while !element("bar.files").label.contains("檔案"), Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertTrue(element("bar.files").label.contains("檔案"), element("bar.files").label)
        let switched = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        switched.name = "15-switched-language"
        switched.lifetime = .keepAlways
        add(switched)
        app.terminate()
    }

    /// 打开了动画，外面在录屏。这里只管操作，看录屏判断动得对不对。
    func test3Motion() throws {
        launch(language: "zh-Hans")
        wait("connect")
        // 新建第二台，换个颜色。
        element("sidebar.new").click()
        fill("address", "10.0.0.8")
        fill("name", "云岭")
        element("tint.wisteria").click()
        Thread.sleep(forTimeInterval: 1)
        segment("跳板机").click()
        Thread.sleep(forTimeInterval: 1.2)
        shoot("16-editor-color")
        segment("直连").click()
        Thread.sleep(forTimeInterval: 0.8)
        element("save").click()
        Thread.sleep(forTimeInterval: 1.5)
        shoot("17-second-server")
        // 点罐子换回第一台，再连接。
        element("server.山涧").click()
        Thread.sleep(forTimeInterval: 1.5)
        element("connect").hover()
        Thread.sleep(forTimeInterval: 1)
        element("connect").press(forDuration: 0.5)
        wait("bar.files", 30)
        Thread.sleep(forTimeInterval: 3)
        for id in ["bar.files", "bar.forwards", "bar.health"] {
            element(id).click()
            Thread.sleep(forTimeInterval: 1.8)
        }
        element("bar.forwards").click()
        Thread.sleep(forTimeInterval: 1.2)
        element("forward.23456").click()
        Thread.sleep(forTimeInterval: 1)
        element("forward.23456").click()
        Thread.sleep(forTimeInterval: 1)
        element("panel.close").click()
        Thread.sleep(forTimeInterval: 1)
        element("bar.newTerminal").click()
        Thread.sleep(forTimeInterval: 1.5)
        app.terminate()
    }

    /// 从访达拖进来上传，再从列表拖出去下载到桌面。结果由 CI 在磁盘和服务器上核对。
    func test4DragWithFinder() throws {
        launch(language: "zh-Hans")
        // 把窗口缩到最小，下面露出访达窗口和桌面。
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
            .press(forDuration: 0.2, thenDragTo: window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 760, dy: 480)))
        wait("connect").click()
        wait("bar.files", 30).click()
        // 双击进入文件夹。
        // 盖在终端上面的列表，测试框架会误报点不到，所以按位置点。
        wait("file.溪流").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleClick()
        XCTAssertTrue(waitFor(element("files.path"), value: "/Users/\(env["SWELL_TEST_USER"] ?? "swelltest")/溪流"))
        shoot("20-small-window")

        let middle = CGVector(dx: 0.5, dy: 0.5)
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        finder.activate()
        let source = finder.descendants(matching: .any).matching(NSPredicate(format: "value == 'drag-in.txt' OR title == 'drag-in.txt'")).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 10), finder.debugDescription)
        source.coordinate(withNormalizedOffset: middle)
            // 慢慢拖，到了停一下再松手：太快的话，访达的拖拽还没跟过来就松开了，文件会弹回去。
            .press(
                forDuration: 0.6, thenDragTo: element("files.list").coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.4)),
                withVelocity: .slow, thenHoldForDuration: 1.5)
        wait("file.drag-in.txt", 20)
        shoot("21-dragged-in")

        app.activate()
        // 外面已经在 Swell 窗口右下方露出一个空的访达窗口。
        let target = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 1)).withOffset(CGVector(dx: 0, dy: 90))
        element("file.drag-in.txt").coordinate(withNormalizedOffset: middle)
            .press(forDuration: 0.6, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 1.5)
        Thread.sleep(forTimeInterval: 5)
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = "22-dragged-out"
        screen.lifetime = .keepAlways
        add(screen)
        app.terminate()
    }

    /// 复制出来的服务器带着同样的转发规则，必然撞端口：要说清是谁占着，并且能换过来。
    func test5SamePortOnTwoServers() throws {
        launch(language: "zh-Hans")
        wait("server.山涧").click()
        wait("connect").click()
        wait("bar.files", 30)
        element("server.山涧").rightClick()
        app.menuItems["复制一份"].firstMatch.click()
        wait("server.山涧 副本").click()
        wait("connect").click()
        wait("bar.files", 30)
        wait("bar.forwards").click()
        wait("forward.takeOver.23456")
        XCTAssertTrue(waitFor(label: "没有转发", "forward.status.23456"))
        shoot("24-held-by-another-server")
        // 面板在滚动时，测试框架会误报这个按钮点不到，所以直接在它的位置点鼠标，和用户的操作一样。
        element("forward.takeOver.23456").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(waitFor(label: "通了", "forward.status.23456"))
        wait("panel.close").click()
        element("server.山涧").click()
        wait("bar.forwards").click()
        wait("forward.takeOver.23456")
        shoot("25-taken-by-the-copy")
        app.terminate()
    }

    func test6FoldersAndOptions() throws {
        launch(language: "zh-Hans")
        wait("server.山涧")

        // 新建服务器时就配好转发，带备注；只填不按“添加”也要存下。
        element("sidebar.new").click()
        fill("address", "127.0.0.1")
        fill("port", env["SWELL_TEST_PORT"] ?? "2222")
        fill("user", env["SWELL_TEST_USER"] ?? "swelltest")
        fill("name", "预配")
        segment("密码").click()
        fill("password", env["SWELL_TEST_PASSWORD"] ?? "")
        segment("端口转发").click()
        fill("forward.listen", "24001")
        fill("forward.target", env["SWELL_TEST_PORT"] ?? "2222")
        element("forward.note").click()
        paste("线上数据库")
        element("forward.add").click()
        wait("editor.forward.24001")
        fill("forward.listen", "24002")
        fill("forward.target", "1")
        shoot("30-forwards-before-connecting")
        element("save").click()

        // 新建文件夹，把它放进去。建了文件夹，侧栏自动变宽。
        app.typeKey("n", modifierFlags: [.command, .shift])
        wait("folder.name").click()
        paste("公司")
        element("folder.save").click()
        wait("folder.公司")
        wait("sidebar.search")
        element("server.预配").rightClick()
        app.menuItems["移到文件夹"].firstMatch.click()
        app.menuItems["公司"].firstMatch.click()
        // 另一台用拖的。
        let middle = CGVector(dx: 0.5, dy: 0.5)
        element("server.云岭").coordinate(withNormalizedOffset: middle)
            .press(forDuration: 0.6, thenDragTo: element("folder.公司").coordinate(withNormalizedOffset: middle), withVelocity: .slow, thenHoldForDuration: 0.8)
        XCTAssertTrue(waitFor(label: "2 台", "folder.公司"), element("folder.公司").label)
        shoot("31-folders")
        element("folder.公司").click()
        XCTAssertTrue(element("server.预配").waitForNonExistence(timeout: 5), "收起来就看不到里面的")
        element("folder.公司").click()
        wait("sidebar.search").click()
        paste("预")
        XCTAssertTrue(element("server.山涧").waitForNonExistence(timeout: 5))
        shoot("32-search")
        element("server.预配").click()
        app.typeKey("a", modifierFlags: .command)

        wait("connect").click()
        wait("bar.files", 30)
        wait("terminal")
        // 连上就自动打开，备注也在。
        wait("bar.forwards").click()
        XCTAssertTrue(waitFor(label: "通了", "forward.status.24001"))
        wait("forward.note.24001")
        wait("forward.status.24002")
        shoot("33-forwards-with-notes")

        // 点终端，面板自己收起来。
        element("terminal").coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.8)).click()
        XCTAssertTrue(element("panel.close").waitForNonExistence(timeout: 5), "点别处要收起来")
        // 按钮照常能开能关。
        element("bar.health").click()
        wait("panel.close")
        element("bar.health").click()
        XCTAssertTrue(element("panel.close").waitForNonExistence(timeout: 5))
        // 文件面板不收。
        element("bar.files").click()
        wait("files.list")
        element("terminal").coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.8)).click()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(element("files.list").exists, "文件面板不该自己收起来")
        element("panel.close").click()

        // 三项指标一直都在。
        for name in ["CPU", "内存", "磁盘"] { XCTAssertTrue(waitFor(label: name, "bar.health"), element("bar.health").label) }

        // 选中后按右键，直接复制。
        Thread.sleep(forTimeInterval: 1)
        element("terminal").coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).click()
        paste("clear; for i in $(seq 60); do echo pickmepickmepickmepickmepickmepickmepickmepickme; done")
        app.typeKey(.return, modifierFlags: [])
        Thread.sleep(forTimeInterval: 2)
        let word = element("terminal").coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        NSPasteboard.general.clearContents()
        word.doubleClick()
        Thread.sleep(forTimeInterval: 0.8)
        word.rightClick()
        shoot("34-right-click-copied")
        XCTAssertEqual(NSPasteboard.general.string(forType: .string)?.hasPrefix("pickme"), true, "\(NSPasteboard.general.string(forType: .string) ?? "空")")
        // 没选中文字时是菜单。
        word.rightClick()
        XCTAssertTrue(app.menuItems["粘贴"].firstMatch.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        // 复制过之后换到别的服务器再回来，不该又说一遍“已复制”。
        element("sidebar.search").click()
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])
        wait("server.云岭").click()
        wait("connect")
        element("server.预配").click()
        XCTAssertFalse(element("terminal.copied").waitForExistence(timeout: 1.2), "没有复制就不该提示")
        // 右键在同一台上再开一个终端，不用复制配置。
        element("server.预配").rightClick()
        app.menuItems["新终端"].firstMatch.click()
        wait("bar.terminal.2")
        element("bar.title").hover()
        Thread.sleep(forTimeInterval: 1)
        shoot("34b-two-terminals-one-server")
        // 列表空白处按右键，能新建文件夹。
        let blank = element("server.山涧").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: 120))
        blank.rightClick()
        XCTAssertTrue(app.menuItems["新建文件夹"].firstMatch.waitForExistence(timeout: 5))
        screen("34c-blank-menu")
        app.menuItems["新建文件夹"].firstMatch.click()
        wait("folder.name")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("folder.name").waitForNonExistence(timeout: 5))

        // 地址平时不显示，停在名字上才有。
        XCTAssertFalse(element("bar.address").exists)
        element("bar.title").hover()
        wait("bar.addressTip")
        shoot("35-address-on-hover")

        // 选项马上生效：标题栏地址、深色界面、配色。
        app.typeKey(",", modifierFlags: .command)
        wait("showsAddress").click()
        wait("bar.address")
        choose("look", "深色")
        screen("36-settings-general")
        app.buttons["终端"].firstMatch.click()
        choose("darkScheme", "Dracula")
        screen("37-settings-terminal")
        choose("terminalLook", "始终浅色")
        Thread.sleep(forTimeInterval: 1)
        screen("38-light-terminal-in-dark-app")
        app.terminate()
    }

    /// 三个主题走一遍：换的时候连接不断，每个主题里主要的东西都能用。外面在录屏。
    func test8Themes() throws {
        // 一个主题出错，后面的也要看到。
        continueAfterFailure = true
        launch(language: "zh-Hans")
        wait("server.山涧").click()
        pick("mac")
        // 回车就是默认按钮。
        wait("connect")
        app.activate()
        app.typeKey(.return, modifierFlags: [])
        wait("bar.files", 30)
        for (index, theme) in ["mac", "fluid", "stream"].enumerated() {
            pick(theme)
            let number = 40 + index * 6
            XCTAssertTrue(element("bar.files").waitForExistence(timeout: 5), "换主题不能断开连接")
            // 换完主题，键盘要在终端里：打的字要真的到服务器上。
            app.typeText("touch typed-\(theme)\n")
            Thread.sleep(forTimeInterval: 1)
            shoot("\(number)-\(theme)-terminal")
            for (offset, panel) in ["health", "forwards", "files"].enumerated() {
                wait("bar.\(panel)").click()
                wait("panel.close")
                shoot("\(number + 1 + offset)-\(theme)-\(panel)")
                if panel == "forwards" {
                    // 光标还在备注里就保存，输入框收走后不能留下焦点框。
                    element("forward.23456").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).hover()
                    wait("forward.edit.23456").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
                    wait("forward.note").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
                    app.typeText("a")
                    shoot("42a-\(theme)-editing-note")
                    element("forward.add").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
                    XCTAssertTrue(element("forward.listen").waitForNonExistence(timeout: 5))
                    Thread.sleep(forTimeInterval: 1)
                    shoot("42b-\(theme)-note-saved")
                }
            }
            wait("file.typed-\(theme)")
            // 面板开着时，旁边露出来的终端照常能点、能打字。
            element("terminal").coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.8)).click()
            app.typeText("touch beside-\(theme)\n")
            Thread.sleep(forTimeInterval: 1)
            app.buttons["刷新"].firstMatch.click()
            wait("file.beside-\(theme)")
            element("panel.close").click()
            XCTAssertTrue(element("panel.close").waitForNonExistence(timeout: 5))
            element("server.云岭").click()
            Thread.sleep(forTimeInterval: 1)
            shoot("\(number + 4)-\(theme)-server")
            element("sidebar.new").click()
            wait("address")
            // 光标应当已经在“地址”里。
            app.typeText("host")
            XCTAssertEqual(element("address").value as? String, "host")
            shoot("\(number + 5)-\(theme)-editor")
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(element("address").waitForNonExistence(timeout: 5), "按 Esc 要能关掉卡片")
            if theme == "fluid" {
                // 搜索：旧的行要立刻消失，不留影子（看录屏）。
                element("sidebar.search").click()
                paste("云")
                XCTAssertTrue(element("server.山涧").waitForNonExistence(timeout: 1), "搜索时旧的行要马上消失")
                shoot("50a-fluid-search")
                app.typeKey(.escape, modifierFlags: [])
                wait("server.山涧")
                // 换深浅，再删一台，看揭开和碎屑。
                element("look.toggle").click()
                Thread.sleep(forTimeInterval: 1.5)
                shoot("58-fluid-other-look")
                element("look.toggle").click()
                Thread.sleep(forTimeInterval: 1.5)
                element("server.山涧 副本").rightClick()
                app.menuItems["删除…"].firstMatch.click()
                wait("confirm").click()
                XCTAssertTrue(element("server.山涧 副本").waitForNonExistence(timeout: 5))
                Thread.sleep(forTimeInterval: 1)
            }
            element("server.山涧").click()
            wait("bar.files")
            Thread.sleep(forTimeInterval: 1)
            if theme == "mac" {
                // 插头：停在行上是插着的，移到它上面松开，点了就拔掉。
                shoot("45a-mac-plugged")
                wait("disconnect").hover()
                shoot("45b-mac-loose")
                element("disconnect").click()
                wait("connect").click()
                wait("bar.files", 30)
                Thread.sleep(forTimeInterval: 1)
            }
        }
        // 关掉动画，面板照样能开能关；看完再打开，后面的用例要量动画的开销。
        for isOn in [false, true] {
            app.typeKey(",", modifierFlags: .command)
            wait("animates").click()
            if !isOn { screen("59-animations-off") }
            closeSettings()
            wait("bar.health").click()
            wait("panel.close")
            element("bar.health").click()
            XCTAssertTrue(element("panel.close").waitForNonExistence(timeout: 3))
        }
        app.terminate()
    }

    /// 连上两台，什么都不做。开销由 scripts/idle.sh 从外面量。
    func test7Idle() throws {
        launch(language: "zh-Hans")
        if let theme = env["SWELL_IDLE_THEME"] { pick(theme) }
        // 前面的用例留下了配置就直接用，单独跑时自己建一台。
        let first = element("empty.new")
        if first.waitForExistence(timeout: 4) {
            first.click()
            fill("address", "127.0.0.1")
            fill("port", env["SWELL_TEST_PORT"] ?? "2222")
            fill("user", env["SWELL_TEST_USER"] ?? "swelltest")
            fill("name", "山涧")
            segment("密码").click()
            fill("password", env["SWELL_TEST_PASSWORD"] ?? "")
            element("save").click()
        }
        wait("server.山涧").click()
        connectAndTrust()
        if !element("server.山涧 副本").exists {
            element("server.山涧").rightClick()
            app.menuItems["复制一份"].firstMatch.click()
        }
        wait("server.山涧 副本").click()
        connectAndTrust()
        shoot("70-idle-\(env["SWELL_IDLE_THEME"] ?? "")")
        Thread.sleep(forTimeInterval: 55)
        XCUIApplication(bundleIdentifier: "com.apple.finder").activate()
        Thread.sleep(forTimeInterval: 45)
        app.terminate()
    }

    /// 连上一台、文件夹里放六台，把“健康”按钮和文件夹那一行的位置交给 scripts/toggle.sh，由它从外面反复点。
    func test9Toggle() throws {
        launch(language: "zh-Hans")
        if let theme = env["SWELL_IDLE_THEME"] { pick(theme) }
        let first = element("empty.new")
        if first.waitForExistence(timeout: 4) {
            first.click()
            fill("address", "127.0.0.1")
            fill("port", env["SWELL_TEST_PORT"] ?? "2222")
            fill("user", env["SWELL_TEST_USER"] ?? "swelltest")
            fill("name", "山涧")
            segment("密码").click()
            fill("password", env["SWELL_TEST_PASSWORD"] ?? "")
            element("save").click()
        }
        if !element("folder.折叠").waitForExistence(timeout: 2) {
            wait("server.山涧").rightClick()
            app.menuItems["移到文件夹"].firstMatch.click()
            app.menuItems["新建文件夹…"].firstMatch.click()
            wait("folder.name").click()
            paste("折叠")
            element("folder.save").click()
            wait("folder.折叠")
            for _ in 0..<5 {
                wait("server.山涧").rightClick()
                app.menuItems["复制一份"].firstMatch.click()
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        wait("server.山涧").click()
        connectAndTrust()
        Thread.sleep(forTimeInterval: 3)
        let health = element("bar.health").frame, folder = element("folder.折叠").frame
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("at \(Int(health.midX)) \(Int(health.midY)) \(Int(folder.midX)) \(Int(folder.midY))", forType: .string)
        Thread.sleep(forTimeInterval: 55)
        app.terminate()
    }

    private func choose(_ id: String, _ title: String) {
        let found = wait(id)
        let button = found.elementType == .popUpButton ? found : found.popUpButtons.firstMatch
        (button.exists ? button : found).click()
        app.menuItems[title].firstMatch.click()
        Thread.sleep(forTimeInterval: 0.6)
    }

    /// 连设置窗口一起拍。
    private func screen(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitFor(label: String, _ id: String) -> Bool {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if element(id).exists, element(id).label.contains(label) { return true }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return false
    }

    /// 开关的值有时是数字、有时是文字，统一成文字再比。
    private func waitFor(_ element: XCUIElement, value: String) -> Bool {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if let current = element.value, "\(current)" == value { return true }
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTContext.runActivity(named: "值是 \(String(describing: element.value))，应为 \(value)") { _ in }
        return false
    }
}
