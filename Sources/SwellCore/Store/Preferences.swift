import Foundation

/// 用户可以改的选项。和服务器一起存在加密的配置里。
public struct Preferences: Codable, Equatable, Sendable {
    /// 界面的深浅。
    public enum Look: String, Codable, CaseIterable, Sendable { case system, light, dark }
    /// 终端的深浅。`app` 是和界面一致。
    public enum TerminalLook: String, Codable, CaseIterable, Sendable { case app, light, dark }

    /// 界面主题的编号，有哪些由界面决定。
    public var theme = "mac"
    /// 播放主题的动画。
    public var animates = true
    public var look = Look.system
    public var terminalLook = TerminalLook.app
    /// 终端配色的编号，有哪些由界面决定；不认识的编号按默认显示。
    public var lightScheme = ""
    public var darkScheme = ""
    /// 标题栏上一直显示“用户@地址”。
    public var showsAddress = false
    /// 鼠标停在服务器名字上时显示“用户@地址”。
    public var hoversAddress = true
    /// 终端里选中文字后，按右键直接复制。
    public var rightClickCopies = true
    /// 终端光标闪烁。默认不闪：闪烁会让系统一直重新合成窗口，什么都不干也费电。
    public var blinksCursor = false
    /// 点别处时，收起健康和端口转发的面板。
    public var autoHidesPanels = true
    /// 侧栏用带名字的宽列表。没选过时为 nil：有文件夹就宽，没有就窄。
    public var widensSidebar: Bool?
    /// 收起侧栏。给没有宽窄之分、只有收放的主题用。
    public var hidesSidebar = false

    public init() {}

    /// 主题功能出现之前就在用的人，界面保持原来的样子。
    static let original = "stream"

    /// 逐项读，缺了或者看不懂就用默认值：以后加选项，旧配置也照样打得开。
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? values.decode(T.self, forKey: key)) ?? fallback }
        theme = read(.theme, Self.original)
        animates = read(.animates, true)
        look = read(.look, .system)
        terminalLook = read(.terminalLook, .app)
        lightScheme = read(.lightScheme, "")
        darkScheme = read(.darkScheme, "")
        showsAddress = read(.showsAddress, false)
        hoversAddress = read(.hoversAddress, true)
        rightClickCopies = read(.rightClickCopies, true)
        blinksCursor = read(.blinksCursor, false)
        autoHidesPanels = read(.autoHidesPanels, true)
        widensSidebar = try? values.decode(Bool.self, forKey: .widensSidebar)
        hidesSidebar = read(.hidesSidebar, false)
    }
}
