import SwellCore
import SwiftUI
import UniformTypeIdentifiers

/// 已连接：标题栏、终端，以及从按钮里冒出来的面板。
struct SessionView: View {
    let server: Server
    let session: Session
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @Environment(TerminalPool.self) private var pool
    @Environment(\.colorScheme) private var scheme
    @State private var isDropping = false
    @State private var attempts = 0

    var body: some View {
        VStack(spacing: 0) {
            SessionBar(server: server, session: session)
            terminal
                .overlay(alignment: .topTrailing) { panel }
                .overlay(alignment: .bottom) { if session.phase != .connected { offlineBanner } }
                .overlay { if isDropping { dropHint } }
                .animation(Motion.layout, value: ui.panel)
                .animation(Motion.bubbleY, value: session.phase)
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropping, perform: drop)
        .onChange(of: isDropping) { if isDropping, session.phase == .connected { ui.panel = .files } }
        .onChange(of: session.terminals) { prune() }
        .onDisappear { prune() }
    }

    private func prune() { pool.keep(Set(workspace.sessions.values.flatMap { $0.terminals.map(\.id) })) }

    private var terminal: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let theme = TerminalTheme.make(server.water, isDark: !workspace.library.terminalFollowsSystem || scheme == .dark)
        return ZStack {
            Color(nsColor: Palette.hex(theme.background))
            if let tab = session.terminals.first(where: { $0.id == session.activeTerminal }) {
                TerminalHost(
                    session: session, tab: tab, theme: theme, fontSize: workspace.library.fontSize,
                    isFocused: ui.panel == nil && !hasCard
                )
                .padding(EdgeInsets(top: 14, leading: 16, bottom: 12, trailing: 6))
                .opacity(session.phase == .connected ? 1 : 0.45)
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(.white.opacity(0.07)) }
        .background { shape.fill(.black).shadow(color: .black.opacity(0.22), radius: 14, y: 6) }
    }

    private var hasCard: Bool {
        ui.editing != nil || ui.confirmation != nil || workspace.broker.current != nil || session.files.overwrite != nil
    }

    // MARK: 面板

    @ViewBuilder private var panel: some View {
        if let panel = ui.panel, session.phase == .connected {
            Group {
                // 锚点对着标题栏上打开它的那个按钮。
                switch panel {
                case .files:
                    Bubble(anchor: UnitPoint(x: 0.90, y: 0)) { FilesPanel(files: session.files).frame(width: 392) }
                case .forwards:
                    Bubble(anchor: UnitPoint(x: 0.68, y: 0)) { ForwardsPanel(server: server, session: session).frame(width: 384) }
                case .health:
                    Bubble(anchor: UnitPoint(x: 0.45, y: 0)) {
                        HealthPanel(monitor: session.health, water: server.water).frame(width: 350)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(10)
            .onExitCommand { ui.panel = nil }
            .id(panel)
        }
    }

    // MARK: 断线

    private var offlineBanner: some View {
        HStack(spacing: 12) {
            Vessel(
                size: 36, paint: .init(server.water), level: session.fill, letter: server.initial, beat: attempts, strength: 1.3)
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
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Palette.card)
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

    // MARK: 拖放上传

    private var dropHint: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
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

// MARK: - 标题栏

private struct SessionBar: View {
    let server: Server
    let session: Session
    @Environment(UIState.self) private var ui

    var body: some View {
        HStack(spacing: 8) {
            Text(server.title).font(Typeface.title(20, .heavy)).lineLimit(1)
            Text(server.subtitle).font(Typeface.code(11.5)).foregroundStyle(Palette.inkSoft).lineLimit(1).truncationMode(.middle)
                .layoutPriority(-1).padding(.trailing, 6)
            tabs
            Spacer(minLength: 8)
            HealthReadout(monitor: session.health, isOn: ui.panel == .health) { ui.toggle(.health) }
            ForwardsReadout(forwards: session.forwards, isOn: ui.panel == .forwards) { ui.toggle(.forwards) }
            Button { ui.toggle(.files) } label: {
                HStack(spacing: 6) {
                    if let progress { ProgressRing(fraction: progress) } else { Image(systemName: "folder.fill") }
                    Text(tr("文件"))
                }
            }
            .buttonStyle(.toggle(ui.panel == .files)).accessibilityIdentifier("bar.files")
        }
        .padding(.leading, 6).padding(.trailing, 4)
        .frame(height: 60)
        .disabled(session.phase != .connected)
    }

    /// 面板关着时，也能从按钮上看到传输进度。
    private var progress: Double? {
        let active = session.files.transfers.active
        guard !active.isEmpty else { return nil }
        let total = active.reduce(0) { $0 + $1.total }
        return total > 0 ? Double(active.reduce(0) { $0 + $1.done }) / Double(total) : 0
    }

    private var tabs: some View {
        HStack(spacing: 6) {
            if session.terminals.count > 1 {
                ForEach(session.terminals) { tab in
                    Button { session.activeTerminal = tab.id } label: { Text("\(tab.number)").font(Typeface.figure(12.5, .bold)) }
                        .buttonStyle(.toggle(session.activeTerminal == tab.id, size: .small))
                        .accessibilityLabel(tr("终端 {0}", tab.number)).accessibilityIdentifier("bar.terminal.\(tab.number)")
                        .contextMenu { Button(tr("关闭终端")) { session.closeTerminal(tab.id) } }
                        .transition(.scale(scale: 0.2).combined(with: .opacity))
                }
            }
            Button { session.newTerminal() } label: { Image(systemName: "plus").font(.system(size: 11, weight: .heavy)) }
                .buttonStyle(.small).help(tr("新终端")).accessibilityLabel(tr("新终端")).accessibilityIdentifier("bar.newTerminal")
        }
        .animation(Motion.bubbleX, value: session.terminals.map(\.id))
    }
}

/// 平时只有一个水滴和延迟；哪项吃紧就改说哪项。
private struct HealthReadout: View {
    let monitor: HealthMonitor
    let isOn: Bool
    let action: () -> Void
    @Environment(\.water) private var water

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                switch monitor.state {
                case .live:
                    let level = monitor.sample?.level ?? .calm
                    Image(systemName: level.symbol)
                        .foregroundStyle(isOn ? water.colors.on : Palette.level(level))
                        .nudge(level, amount: 0.4)
                    Text(text).font(Typeface.figure(13, .bold)).contentTransition(.numericText())
                case .waiting:
                    Image(systemName: "drop")
                case .off, .unavailable:
                    Image(systemName: "drop")
                    Text(tr("无数据"))
                }
            }
            .animation(Motion.settle, value: text)
        }
        .buttonStyle(.toggle(isOn))
        .help(tr("健康状态"))
        .accessibilityLabel("\(tr("健康状态")) \(text)")
        .accessibilityIdentifier("bar.health")
    }

    private var text: String {
        guard let sample = monitor.sample else { return "" }
        guard let concern = sample.concern else { return Format.latency(sample.latency) }
        return "\(concern.title) \(Format.percent(sample.value(of: concern)))"
    }
}

/// 全通时只有条数；有没成的就写“成了几条/共几条”，再加一个记号，不用点开也知道。
private struct ForwardsReadout: View {
    let forwards: Forwarder
    let isOn: Bool
    let action: () -> Void
    @Environment(\.water) private var water

    var body: some View {
        let total = forwards.wanted.count
        let good = forwards.good.count
        let trouble: ForwardMark? = !forwards.failed.isEmpty ? .failed : !forwards.doubtful.isEmpty ? .doubtful : nil
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.left.arrow.right")
                if total > 0 { Text(good == total ? "\(total)" : "\(good)/\(total)").font(Typeface.figure(13, .bold)) }
                if let trouble {
                    Image(systemName: trouble.symbol).foregroundStyle(isOn ? water.colors.on : trouble.color)
                        .transition(.scale(scale: 0.2).combined(with: .opacity))
                }
            }
            .nudge(trouble, amount: 0.3)
            .animation(Motion.bubbleX, value: trouble)
        }
        .buttonStyle(.toggle(isOn))
        .help(([tr("端口转发")] + forwards.summary.map(\.text)).joined(separator: "\n"))
        .accessibilityLabel(([tr("端口转发")] + forwards.summary.map(\.text)).joined(separator: " "))
        .accessibilityIdentifier("bar.forwards")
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
                .buttonStyle(.small).accessibilityLabel(tr("关闭")).accessibilityIdentifier("panel.close")
        }
        .padding(.horizontal, 18).padding(.top, 16)
    }
}
