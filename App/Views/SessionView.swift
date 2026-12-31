import SwellCore
import SwiftUI
import UniformTypeIdentifiers

/// 已连接：标题栏、水面、终端，以及从右侧滑出的抽屉。
struct SessionView: View {
    let server: Server
    let session: Session
    @Environment(Workspace.self) private var workspace
    @Environment(UIState.self) private var ui
    @Environment(TerminalPool.self) private var pool
    @State private var isDropping = false

    private var sample: HealthSample? { session.health.sample }
    private var level: HealthLevel { sample?.level ?? .calm }

    var body: some View {
        VStack(spacing: 0) {
            SessionBar(server: server, session: session)
            ZStack(alignment: .top) {
                terminal.padding(.top, WaterLine.height)
                WaterLine(
                    level: level, load: sample?.cpu ?? 0, beat: session.health.beat,
                    color: session.phase == .connected ? Palette.level(level) : Palette.inkFaint)
            }
            .overlay(alignment: .trailing) { drawer }
            .overlay(alignment: .bottom) { if session.phase != .connected { offlineBanner } }
            .overlay { if isDropping { dropHint } }
            .animation(Motion.drawer, value: ui.panel)
            .animation(Motion.drawer, value: session.phase)
            .clipped()
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropping, perform: drop)
        .onChange(of: isDropping) { if isDropping, session.phase == .connected { ui.panel = .files } }
        .onChange(of: session.terminals) { prune() }
        .onDisappear { prune() }
    }

    private func prune() { pool.keep(Set(workspace.sessions.values.flatMap { $0.terminals.map(\.id) })) }

    private var terminal: some View {
        ZStack {
            Palette.water
            if let tab = session.terminals.first(where: { $0.id == session.activeTerminal }) {
                TerminalHost(
                    session: session, tab: tab, fontSize: workspace.library.fontSize, isFocused: ui.panel == nil && !hasCard
                )
                .padding(.leading, 12).padding(.trailing, 4).padding(.bottom, 8)
                .opacity(session.phase == .connected ? 1 : 0.45)
            }
        }
    }

    private var hasCard: Bool {
        ui.editing != nil || ui.confirmation != nil || workspace.broker.current != nil || session.files.overwrite != nil
    }

    // MARK: 抽屉

    @ViewBuilder private var drawer: some View {
        if let panel = ui.panel, session.phase == .connected {
            Drawer {
                switch panel {
                case .files: FilesPanel(files: session.files)
                case .forwards: ForwardsPanel(server: server, session: session)
                case .health: HealthPanel(monitor: session.health)
                }
            }
            .frame(width: panel == .files ? 390 : 330)
            .frame(maxHeight: panel == .health ? healthHeight : .infinity)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, WaterLine.height + 6).padding([.trailing, .bottom], 10)
            .onExitCommand { ui.panel = nil }
            // 底板和里面的内容作为一个整体滑动；不加的话各算各的，文字会跑出边缘。
            .geometryGroup()
            .transition(.move(edge: .trailing))
            // 每个抽屉是独立的一块：换的时候旧的滑走，新的滑进来。
            .id(panel)
        }
    }

    /// 只有 Linux 服务器有流量那一行。
    private var healthHeight: CGFloat { sample == nil ? 110 : sample?.received == nil ? 366 : 390 }

    // MARK: 断线

    private var offlineBanner: some View {
        HStack(spacing: 12) {
            if session.phase == .connecting { Ripples(color: Palette.accent).frame(width: 24, height: 24) }
            Text(offlineText).font(Typeface.body(12.5)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            if session.phase == .connecting {
                Button(tr("停止")) { session.disconnect() }.buttonStyle(StreamButton(isCompact: true))
            } else {
                Button(tr("关闭")) { session.disconnect() }.buttonStyle(.quiet)
                Button(tr("重新连接")) { session.connect() }.buttonStyle(.primary).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("reconnect")
            }
        }
        .padding(.leading, 16).padding([.trailing, .vertical], 10)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.stone)
                .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.hairline) }
                .shadow(color: Palette.shadow.opacity(0.20), radius: 22, y: 10)
        }
        .frame(maxWidth: 560)
        .padding(18)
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
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Palette.accent, lineWidth: 2)
            .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.accent.opacity(0.08)) }
            .overlay(alignment: .leading) {
                Label(tr("松手上传到 {0}", session.files.path), systemImage: "arrow.up")
                    .font(Typeface.title(14)).foregroundStyle(Palette.onAccent)
                    .padding(.horizontal, 16).frame(height: 38)
                    .background { Capsule().fill(Palette.accent) }
                    .padding(32)
            }
            .padding(8)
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
        HStack(spacing: 4) {
            Text(server.title).font(Typeface.title(14)).lineLimit(1).padding(.trailing, 8)
            tabs
            Spacer(minLength: 12)
            HealthReadout(monitor: session.health, isOn: ui.panel == .health) { ui.toggle(.health) }
            Button { ui.toggle(.forwards) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.left.arrow.right")
                    if activeForwards > 0 { Text("\(activeForwards)").font(Typeface.figure(11)) }
                }
            }
            .buttonStyle(.quiet(isOn: ui.panel == .forwards)).help(tr("端口转发")).accessibilityLabel(tr("端口转发"))
            .accessibilityIdentifier("bar.forwards")
            Button { ui.toggle(.files) } label: {
                HStack(spacing: 5) {
                    if let progress { ProgressRing(fraction: progress) } else { Image(systemName: "folder") }
                    Text(tr("文件"))
                }
            }
            .buttonStyle(.quiet(isOn: ui.panel == .files)).accessibilityIdentifier("bar.files")
        }
        .padding(.leading, 16).padding(.trailing, 10)
        .frame(height: 40)
        .disabled(session.phase != .connected)
    }

    private var activeForwards: Int { session.forwardStates.values.filter { $0 == .on }.count }

    /// 抽屉关着时，也能从按钮上看到传输进度。
    private var progress: Double? {
        let active = session.files.transfers.active
        guard !active.isEmpty else { return nil }
        let total = active.reduce(0) { $0 + $1.total }
        return total > 0 ? Double(active.reduce(0) { $0 + $1.done }) / Double(total) : 0
    }

    @ViewBuilder private var tabs: some View {
        if session.terminals.count > 1 {
            ForEach(session.terminals) { tab in
                Button { session.activeTerminal = tab.id } label: { Text("\(tab.number)").font(Typeface.figure(12)) }
                    .buttonStyle(.quiet(isOn: session.activeTerminal == tab.id))
                    .accessibilityLabel(tr("终端 {0}", tab.number)).accessibilityIdentifier("bar.terminal.\(tab.number)")
                    .contextMenu { Button(tr("关闭终端")) { session.closeTerminal(tab.id) } }
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        Button {
            withAnimation(Motion.trailing) { session.newTerminal() }
        } label: {
            Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
        }
        .buttonStyle(.quiet).help(tr("新终端")).accessibilityLabel(tr("新终端")).accessibilityIdentifier("bar.newTerminal")
    }
}

/// 平时只有一个水滴和延迟；哪项吃紧就改说哪项。
private struct HealthReadout: View {
    let monitor: HealthMonitor
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                switch monitor.state {
                case .live:
                    let level = monitor.sample?.level ?? .calm
                    Image(systemName: level.symbol).foregroundStyle(Palette.level(level)).nudge(level, amount: 0.4)
                    Text(text).font(Typeface.figure(12)).contentTransition(.numericText())
                case .waiting:
                    Image(systemName: "drop").foregroundStyle(Palette.inkFaint)
                case .off, .unavailable:
                    Image(systemName: "drop").foregroundStyle(Palette.inkFaint)
                    Text(tr("无数据")).font(Typeface.figure(12))
                }
            }
            .animation(Motion.settle, value: text)
        }
        .buttonStyle(.quiet(isOn: isOn))
        .help(tr("健康状态"))
        .accessibilityLabel("\(tr("健康状态")) \(text)")
        .accessibilityIdentifier("bar.health")
    }

    private var text: String {
        guard let sample = monitor.sample else { return "" }
        guard let concern = sample.concern else { return Format.latency(sample.latency) }
        let value: Double? =
            switch concern {
            case .cpu: sample.cpu
            case .memory: sample.memory
            case .disk: sample.disk
            }
        return "\(concern.title) \(Format.percent(value))"
    }
}

struct ProgressRing: View {
    let fraction: Double

    var body: some View {
        Circle().stroke(Palette.ink.opacity(0.15), lineWidth: 2)
            .overlay {
                Circle().trim(from: 0, to: max(fraction, 0.03))
                    .stroke(Palette.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 12, height: 12)
            .animation(Motion.settle, value: fraction)
    }
}

/// 抽屉顶上的一行：标题和关闭。
struct PanelHeader<Accessory: View>: View {
    let title: String
    @ViewBuilder var accessory: Accessory
    @Environment(UIState.self) private var ui

    init(title: String, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 2) {
            Text(title).font(Typeface.title(15)).lineLimit(1).truncationMode(.middle)
            Spacer()
            accessory
            Button { ui.panel = nil } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                .buttonStyle(.quiet).accessibilityLabel(tr("关闭")).accessibilityIdentifier("panel.close")
        }
        .padding(.leading, 18).padding(.trailing, 10).padding(.top, 10)
    }
}
