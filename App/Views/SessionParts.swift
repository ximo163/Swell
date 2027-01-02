import SwellCore
import SwiftUI
import UniformTypeIdentifiers

// 连接页的零件。摆在哪里、怎么出来由主题决定，这里只管它们各自做什么。

/// 管拖放上传和清理关掉的终端。里面放什么由主题给，参数是“文件正拖在上面”。
struct SessionScaffold<Content: View>: View {
    let server: Server
    let session: Session
    @ViewBuilder let content: (Bool) -> Content
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @Environment(TerminalPool.self) private var pool
    @State private var isDropping = false

    var body: some View {
        content(isDropping)
            .onDrop(of: [.fileURL], isTargeted: $isDropping, perform: drop)
            .onChange(of: isDropping) { if isDropping, session.phase == .connected { ui.panel = .files } }
            .onChange(of: session.terminals) { prune() }
            .onDisappear { prune() }
    }

    private func prune() { pool.keep(Set(workspace.sessions.values.flatMap { $0.terminals.map(\.id) })) }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard session.phase == .connected else { return false }
        Task {
            var urls: [URL] = []
            for provider in providers { if let url = await provider.fileURL() { urls.append(url) } }
            await session.files.openIfNeeded()
            session.files.upload(urls)
        }
        return true
    }
}

extension NSItemProvider {
    fileprivate func fileURL() async -> URL? {
        await withCheckedContinuation { continuation in
            _ = loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
        }
    }
}

// MARK: - 终端

extension Preferences {
    func terminalIsDark(_ scheme: ColorScheme) -> Bool { terminalLook == .app ? scheme == .dark : terminalLook == .dark }

    func terminalTheme(_ water: Tint, isDark: Bool) -> TerminalTheme {
        TerminalScheme.theme(isDark ? darkScheme : lightScheme, isDark: isDark, water: water)
    }
}

/// 当前那一页终端，撑满给它的地方。圆角、影子由外面加。
struct TerminalStage: View {
    let server: Server
    let session: Session
    var insets = EdgeInsets(top: 10, leading: 12, bottom: 8, trailing: 4)
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let options = workspace.library.preferences
        let theme = options.terminalTheme(server.water, isDark: options.terminalIsDark(scheme))
        ZStack {
            Color(nsColor: Palette.hex(theme.background))
            if let tab = session.terminals.first(where: { $0.id == session.activeTerminal }) {
                TerminalHost(
                    session: session, tab: tab, theme: theme, fontSize: workspace.library.fontSize,
                    isFocused: probeVariant == "nofocus" || ui.panel == nil && !hasCard
                )
                .padding(insets)
                .opacity(session.phase == .connected ? 1 : 0.45)
            }
        }
    }

    private var hasCard: Bool {
        ui.editing != nil || ui.confirmation != nil || ui.naming != nil || workspace.broker.current != nil || session.files.overwrite != nil
    }
}

extension View {
    /// 盖在终端上的三种提示：断线了、松手就上传、已复制。
    func sessionNotes(_ server: Server, _ session: Session, isDropping: Bool) -> some View {
        modifier(SessionNotes(server: server, session: session, isDropping: isDropping))
    }
}

private struct SessionNotes: ViewModifier {
    let server: Server
    let session: Session
    let isDropping: Bool
    @Environment(TerminalPool.self) private var pool
    @State private var attempts = 0
    @State private var showsCopied = false
    @State private var noticed = 0

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) { if session.phase != .connected { offlineBanner } }
            .overlay { if isDropping { dropHint } }
            .overlay(alignment: .bottom) { if showsCopied { copiedNote } }
            .animation(Motion.bubbleY, value: session.phase)
            // 只认出现之后发生的复制。次数是全 App 共用的，刚出现时拿它来比，以前复制过就会误报。
            .onChange(of: pool.copies) { _, copies in noticed = copies }
            .task(id: noticed) {
                guard noticed > 0 else { return }
                withAnimation(Motion.bubbleX) { showsCopied = true }
                try? await Task.sleep(for: .seconds(1.2))
                guard !Task.isCancelled else { return }
                withAnimation(Motion.settle) { showsCopied = false }
            }
    }

    private var copiedNote: some View {
        Label(tr("已复制"), systemImage: "checkmark").font(Typeface.title(13)).foregroundStyle(server.water.colors.on)
            .padding(.horizontal, 16).frame(height: 34)
            .background { Capsule().fill(server.water.colors.base).shadow(color: .black.opacity(0.3), radius: 10, y: 4) }
            .padding(.bottom, 18)
            .transition(.scale(scale: 0.5).combined(with: .opacity))
            .allowsHitTesting(false).accessibilityIdentifier("terminal.copied")
    }

    private var offlineBanner: some View {
        HStack(spacing: 12) {
            Themes.current.badge(server, session, size: 36, beat: attempts)
            Text(offlineText).font(Typeface.body(13, .medium)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            if session.phase == .connecting {
                Button(tr("停止")) { session.disconnect() }.buttonStyle(.secondary)
            } else {
                Button(tr("关闭")) { session.disconnect() }.buttonStyle(.secondary)
                Button(tr("重新连接")) { session.connect() }.buttonStyle(.primary).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("reconnect")
            }
        }
        .padding(13)
        .background {
            RoundedRectangle(cornerRadius: Radius.banner, style: .continuous).fill(Palette.card)
                .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
        }
        .frame(maxWidth: 600)
        .padding(18)
        .task(id: session.phase) {
            while session.phase == .connecting, !Task.isCancelled {
                attempts += 1
                try? await Task.sleep(for: .milliseconds(900))
            }
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var offlineText: String {
        switch session.phase {
        case .lost(let text), .failed(let text): text
        case .connecting: tr("正在重新连接…")
        case .idle, .connected: ""
        }
    }

    private var dropHint: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.stage, style: .continuous)
        let colors = server.water.colors
        return shape.fill(colors.base.opacity(0.22))
            .overlay { shape.strokeBorder(colors.base, lineWidth: 3) }
            .overlay(alignment: .bottomLeading) {
                Label(tr("松手上传到 {0}", session.files.path), systemImage: "arrow.up")
                    .font(Typeface.title(15)).foregroundStyle(colors.on).lineLimit(1)
                    .padding(.horizontal, 20).frame(height: 44)
                    .background { Capsule().fill(colors.base) }
                    .padding(22)
            }
            .allowsHitTesting(false)
    }
}

// MARK: - 它是谁

/// 标题栏上的服务器名称。停在上面浮出“用户@地址”，也可以一直写在下面，由用户在设置里选。
struct ServerHeading: View {
    let server: Server
    let size: CGFloat
    /// 不写地址时，下面写这一句。
    var note: String?
    @Environment(Workspace.self) private var workspace
    @State private var isOver = false

    var body: some View {
        let options = workspace.library.preferences
        VStack(alignment: .leading, spacing: 0) {
            Text(server.title).font(Typeface.title(size, .heavy)).lineLimit(1)
                .contentShape(Rectangle()).onHover { isOver = $0 }
                // 放在浮出来的地址前面，否则两个会被当成同一个元素。
                .accessibilityIdentifier("bar.title")
                .overlay(alignment: .bottomLeading) { if isOver, options.hoversAddress { tip } }
                .zIndex(1)
            // 写在名称下面，窗口窄的时候也不和右边的按钮抢地方。
            if options.showsAddress {
                Text(server.subtitle).font(Typeface.code(10.5)).foregroundStyle(Palette.inkSoft).lineLimit(1).truncationMode(.middle)
                    .accessibilityIdentifier("bar.address")
            } else if let note {
                Text(note).font(Typeface.body(11.5)).foregroundStyle(Palette.inkSoft).lineLimit(1)
            }
        }
    }

    private var tip: some View {
        Text(server.subtitle).font(Typeface.code(12)).fixedSize()
            .padding(.horizontal, 12).frame(height: 30)
            .background { Capsule().fill(Palette.card).shadow(color: .black.opacity(0.28), radius: 10, y: 4) }
            .offset(y: 36)
            .allowsHitTesting(false).accessibilityIdentifier("bar.addressTip")
            .transition(.opacity.animation(.easeOut(duration: 0.12)))
    }
}

// MARK: - 三个面板

/// 面板里的内容，不带底板。
struct PanelContent: View {
    let panel: UIState.Panel
    let server: Server
    let session: Session

    var body: some View {
        switch panel {
        case .files: FilesPanel(files: session.files)
        case .forwards: ForwardsPanel(server: server, session: session)
        case .health: HealthPanel(monitor: session.health, water: server.water).fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension UIState.Panel {
    /// 点别处要不要收起来。文件面板不收：要一边看终端一边传文件。
    func hidesOnOutsideClick(_ options: Preferences) -> Bool { self != .files && options.autoHidesPanels }
}

/// 面板顶上的一行：标题和关闭。
struct PanelHeader<Accessory: View>: View {
    let title: String
    @ViewBuilder var accessory: Accessory
    @Environment(UIState.self) private var ui

    init(title: String, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(Typeface.title(18, .heavy)).lineLimit(1).truncationMode(.middle)
            Spacer()
            accessory
            Button { ui.panel = nil } label: { Image(systemName: "xmark").font(.system(size: 10.5, weight: .heavy)) }
                .buttonStyle(.icon).accessibilityLabel(tr("关闭")).accessibilityIdentifier("panel.close")
        }
        .padding(.horizontal, 18).padding(.top, 16)
    }
}

// MARK: - 打开面板的三个入口

/// CPU、内存、磁盘一直都在，哪项吃紧哪项变色。窗口够宽就写名字和延迟，不够就换成图标。
///
/// 它每几秒就有新数，所以里面不放动画，也不用 `ViewThatFits`：那样每一帧都要把几种排法各量一遍，
/// 实测什么都不干也能占满一个核。
struct HealthLabel: View {
    let monitor: HealthMonitor
    let isOn: Bool
    let isWide: Bool
    @Environment(\.water) private var water

    var body: some View {
        let sign = Themes.current.signs.latency
        switch monitor.state {
        case .live:
            HStack(spacing: isWide ? 12 : 8) {
                if isWide {
                    HStack(spacing: 4) {
                        Image(systemName: sign).foregroundStyle(isOn ? water.colors.lit : Palette.calm)
                        Text(Format.latency(monitor.sample?.latency)).font(Typeface.figure(13, .bold))
                    }
                }
                ForEach(HealthMetric.allCases, id: \.self) { metric in
                    HealthFigure(
                        metric: metric, value: Format.percent(monitor.sample?.value(of: metric)), level: monitor.sample?.level(of: metric) ?? .calm,
                        isNamed: isWide, isOn: isOn, theme: Themes.current.id
                    )
                    .equatable()
                }
            }
            .fixedSize()
        case .waiting:
            Image(systemName: sign)
        case .off, .unavailable:
            HStack(spacing: 6) {
                Image(systemName: sign)
                Text(tr("无数据"))
            }
        }
    }

    static func spoken(_ monitor: HealthMonitor) -> String {
        ([tr("健康状态")] + HealthMetric.allCases.map { "\($0.title) \(Format.percent(monitor.sample?.value(of: $0)))" }).joined(separator: " ")
    }
}

/// 一项读数。写出来的字没变就不重画。
private struct HealthFigure: View, Equatable {
    let metric: HealthMetric
    let value: String
    let level: HealthLevel
    let isNamed: Bool
    let isOn: Bool
    /// 换了主题也要重画。
    let theme: String
    @Environment(\.water) private var water

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.metric == b.metric && a.value == b.value && a.level == b.level && a.isNamed == b.isNamed && a.isOn == b.isOn && a.theme == b.theme
    }

    var body: some View {
        HStack(spacing: 4) {
            if isNamed {
                Text(metric.title).font(Typeface.body(11.5, .medium)).opacity(0.72)
            } else {
                Image(systemName: metric.symbol).font(.system(size: 11, weight: .semibold))
            }
            Text(value).font(Typeface.figure(13, .bold))
            // 颜色之外再加个形状，色弱时也看得出。
            if level > .calm { Image(systemName: "exclamationmark.circle.fill").font(.system(size: 10)) }
        }
        .foregroundStyle(isOn ? water.colors.lit : level == .calm ? Palette.ink : Palette.level(level))
    }
}

/// 全通时只有条数；有没成的就写“成了几条/共几条”，再加一个记号，不用点开也知道。
struct ForwardsLabel: View {
    let forwards: Forwarder
    let isOn: Bool
    @Environment(\.water) private var water

    var body: some View {
        let total = forwards.wanted.count
        let good = forwards.good.count
        let trouble: ForwardMark? = !forwards.failed.isEmpty ? .failed : !forwards.doubtful.isEmpty ? .doubtful : nil
        HStack(spacing: 5) {
            Image(systemName: "arrow.left.arrow.right")
            if total > 0 { Text(good == total ? "\(total)" : "\(good)/\(total)").font(Typeface.figure(13, .bold)) }
            if let trouble {
                Image(systemName: trouble.symbol).foregroundStyle(isOn ? water.colors.lit : trouble.color)
                    .transition(.scale(scale: 0.2).combined(with: .opacity))
            }
        }
        .nudge(trouble, amount: 0.3)
        .animation(Motion.bubbleX, value: trouble)
    }

    static func spoken(_ forwards: Forwarder, _ separator: String) -> String {
        ([tr("端口转发")] + forwards.summary.map(\.text)).joined(separator: separator)
    }
}

/// 面板关着时，也能从这里看到传输进度。
struct FilesLabel: View {
    let files: FileBrowser

    var body: some View {
        HStack(spacing: 6) {
            if let progress { ProgressRing(fraction: progress) } else { Image(systemName: "folder.fill") }
            Text(tr("文件"))
        }
    }

    private var progress: Double? {
        let active = files.transfers.active
        guard !active.isEmpty else { return nil }
        let total = active.reduce(0) { $0 + $1.total }
        return total > 0 ? Double(active.reduce(0) { $0 + $1.done }) / Double(total) : 0
    }
}

struct PanelLabel: View {
    let panel: UIState.Panel
    let session: Session
    let isOn: Bool
    var isWide = true

    var body: some View {
        switch panel {
        case .health: HealthLabel(monitor: session.health, isOn: isOn, isWide: isWide)
        case .forwards: ForwardsLabel(forwards: session.forwards, isOn: isOn)
        case .files: FilesLabel(files: session.files)
        }
    }
}

extension View {
    /// 入口的悬停提示、读屏文字和测试用的编号。
    func panelEntry(_ panel: UIState.Panel, _ session: Session) -> some View { modifier(PanelEntry(panel: panel, session: session)) }
}

private struct PanelEntry: ViewModifier {
    let panel: UIState.Panel
    let session: Session

    func body(content: Content) -> some View {
        content.help(help).accessibilityLabel(spoken).accessibilityIdentifier("bar.\(panel.rawValue)")
    }

    private var help: String {
        switch panel {
        case .health: tr("健康状态")
        case .forwards: ForwardsLabel.spoken(session.forwards, "\n")
        case .files: tr("文件")
        }
    }

    private var spoken: String {
        switch panel {
        case .health: HealthLabel.spoken(session.health)
        case .forwards: ForwardsLabel.spoken(session.forwards, " ")
        case .files: tr("文件")
        }
    }
}

/// 一个入口按钮，长什么样由主题的开关型按钮决定。
struct PanelButton: View {
    let panel: UIState.Panel
    let session: Session
    var isWide = true
    @Environment(UIState.self) private var ui

    var body: some View {
        let isOn = ui.panel == panel
        Button { ui.toggle(panel) } label: { PanelLabel(panel: panel, session: session, isOn: isOn, isWide: isWide) }
            .buttonStyle(.toggle(isOn))
            .panelEntry(panel, session)
            // 右边的按钮不让步，地方不够时缩左边的名字和地址。
            .fixedSize()
    }
}

struct ProgressRing: View {
    let fraction: Double

    var body: some View {
        Circle().stroke(.foreground.opacity(0.25), lineWidth: 2.5)
            .overlay {
                Circle().trim(from: 0, to: max(fraction, 0.03))
                    .stroke(.foreground, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 13, height: 13)
            .animation(Motion.settle, value: fraction)
    }
}
