import AppKit
import SwellCore
import SwiftTerm
import SwiftUI

/// 保管每一页终端的视图。切换服务器或页签时视图不销毁，画面和回滚都在。
@MainActor @Observable
final class TerminalPool {
    /// 右键复制过几次，界面据此提示一声。
    private(set) var copies = 0
    /// 选中文字后按右键是不是直接复制。
    @ObservationIgnored var rightClickCopies: () -> Bool = { true }
    /// 光标闪不闪。程序自己要求的样子（比如有的编辑器）优先。
    @ObservationIgnored var blinksCursor = false {
        didSet { if blinksCursor != oldValue { for entry in entries.values { entry.view.setCursor(blinks: blinksCursor) } } }
    }
    @ObservationIgnored private var entries: [UUID: Entry] = [:]

    private final class Entry {
        let view: LocalProcessTerminalView
        let bridge: Bridge
        var epoch = -1
        /// 现在放在哪个 `TerminalHost` 里。
        var host = 0
        init(view: LocalProcessTerminalView, bridge: Bridge) {
            self.view = view
            self.bridge = bridge
        }
    }

    /// 换主题、翻页时新旧两个界面会同时在一小会儿，视图只有一个，归后来的那个；
    /// 正在退场的再来要，就给它 nil，否则视图会跟着它一起消失。
    func view(for tab: TerminalTab, in session: Session, host: Int) -> LocalProcessTerminalView? {
        let entry: Entry
        if let existing = entries[tab.id] {
            guard host >= existing.host else { return nil }
            entry = existing
        } else {
            let view = TerminalPane(frame: NSRect(x: 0, y: 0, width: 800, height: 480))
            view.rightClickCopies = { [weak self] in self?.rightClickCopies() ?? false }
            view.onCopy = { [weak self] in self?.copies += 1 }
            view.setAccessibilityElement(true)
            view.setAccessibilityRole(.textArea)
            view.setAccessibilityIdentifier("terminal")
            view.setCursor(blinks: blinksCursor)
            let bridge = Bridge(session: session, tab: tab.id)
            view.processDelegate = bridge
            entry = Entry(view: view, bridge: bridge)
            entries[tab.id] = entry
        }
        entry.host = host
        if entry.epoch != tab.epoch, let command = session.shellCommand {
            let isReconnect = entry.epoch >= 0
            entry.epoch = tab.epoch
            entry.bridge.epoch = tab.epoch
            // 等视图放进窗口、有了真实尺寸再启动，服务器一开始就拿到正确的行列数。
            DispatchQueue.main.async {
                if isReconnect { entry.view.feed(text: "\r\n") }
                entry.view.startProcess(
                    executable: command.path, args: command.arguments, environment: command.environment.map { "\($0.key)=\($0.value)" })
            }
        }
        return entry.view
    }

    /// 丢掉已经关闭的页。
    func keep(_ alive: Set<UUID>) {
        for (id, entry) in entries where !alive.contains(id) {
            entry.view.terminate()
            entry.view.removeFromSuperview()
            entries[id] = nil
        }
    }
}

/// 带右键操作的终端。选中了文字就直接复制；没选中、或者关掉了这个选项，就弹出菜单。
/// 程序自己接管了鼠标时（比如开了鼠标支持的 vim），没选中文字的右键仍然交给它。
private final class TerminalPane: LocalProcessTerminalView {
    var rightClickCopies: () -> Bool = { false }
    var onCopy: () -> Void = {}
    private var isCopying = false

    override func rightMouseDown(with event: NSEvent) {
        if rightClickCopies(), let text = getSelection(), !text.isEmpty {
            isCopying = true
            copy(self)
            // 取消选中：看得出已经复制了，再按一次右键就是菜单，可以粘贴。
            selectNone()
            onCopy()
            return
        }
        // 菜单每次现做，换了语言也跟着换。
        let menu = NSMenu()
        for (title, action) in [
            (tr("复制"), #selector(copy(_:))), (tr("粘贴"), #selector(paste(_:))), (tr("全选"), #selector(selectAll(_:))),
        ] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        self.menu = menu
        super.rightMouseDown(with: event)
    }

    override func rightMouseUp(with event: NSEvent) {
        if isCopying { isCopying = false } else { super.rightMouseUp(with: event) }
    }
}

/// 把终端里进程结束的消息转给 `Session`。
@MainActor
private final class Bridge: LocalProcessTerminalViewDelegate {
    weak var session: Session?
    let tab: UUID
    var epoch = 0

    init(session: Session, tab: UUID) {
        self.session = session
        self.tab = tab
    }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func processTerminated(source: TerminalView, exitCode: Int32?) { session?.terminalEnded(tab, epoch: epoch) }
}

struct TerminalHost: NSViewRepresentable {
    let session: Session
    let tab: TerminalTab
    let theme: TerminalTheme
    let fontSize: Double
    let isFocused: Bool
    @Environment(TerminalPool.self) private var pool

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator {
        private static var count = 0
        /// 越晚出现的越大。
        let number: Int
        var theme: TerminalTheme?
        var shown: UUID?
        var wantsFocus = false

        init() {
            Self.count += 1
            number = Self.count
        }

        /// 把键盘交给终端。卡片或面板淡出结束时，SwiftUI 会把焦点收走，所以动画之后要再确认；
        /// 用户已经在别的输入框里打字时不抢。
        func claimFocus(for view: NSView) {
            for delay in [0, 0.2, 0.6] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak view] in
                    guard let self, self.wantsFocus, let view, let window = view.window, window.firstResponder !== view,
                        !(window.firstResponder is NSText)
                    else { return }
                    window.makeFirstResponder(view)
                }
            }
        }
    }

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ container: NSView, context: Context) {
        guard let view = pool.view(for: tab, in: session, host: context.coordinator.number) else {
            context.coordinator.wantsFocus = false
            return
        }
        let isNew = view.superview !== container
        if isNew {
            container.subviews.forEach { $0.removeFromSuperview() }
            view.frame = container.bounds
            view.autoresizingMask = [.width, .height]
            container.addSubview(view)
        }
        if isNew || context.coordinator.theme != theme {
            view.apply(theme)
            context.coordinator.theme = theme
        }
        if view.font.pointSize != fontSize { view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular) }
        // 刚打开、切换页签、或者关掉面板时，把键盘还给终端。
        let shouldClaim = isFocused && (isNew || context.coordinator.shown != tab.id || !context.coordinator.wantsFocus)
        context.coordinator.shown = tab.id
        context.coordinator.wantsFocus = isFocused
        if shouldClaim { context.coordinator.claimFocus(for: view) }
    }
}

extension LocalProcessTerminalView {
    /// 现在的样子和重置之后的样子要分别设。
    fileprivate func setCursor(blinks: Bool) {
        let style: CursorStyle = blinks ? .blinkBlock : .steadyBlock
        setCursorStyle(style)
        setDefaultCursorStyle(style)
    }

    fileprivate func apply(_ theme: TerminalTheme) {
        installColors(theme.ansi.map { value in
            SwiftTerm.Color(red8: UInt16(value >> 16 & 0xFF), green8: UInt16(value >> 8 & 0xFF), blue8: UInt16(value & 0xFF))
        })
        nativeForegroundColor = Palette.hex(theme.foreground)
        nativeBackgroundColor = Palette.hex(theme.background)
        caretColor = Palette.hex(theme.caret)
        selectedTextBackgroundColor = Palette.hex(theme.selection)
    }
}
