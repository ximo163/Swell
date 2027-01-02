import Foundation
import Observation

/// 核心层的入口。界面只需要持有它：读状态、调方法，不碰 ssh 的细节。
@MainActor @Observable
public final class Workspace {
    public let library: ServerLibrary
    public let broker = AskBroker()
    /// 不参与界面观察：界面观察的是每个 `Session` 自己的状态。
    @ObservationIgnored public private(set) var sessions: [UUID: Session] = [:]
    public var selection: UUID?

    @ObservationIgnored private let runtime: Runtime

    public init(storage: ConfigStorage, helperPath: String) {
        // 往已关闭的管道写数据时返回错误，而不是结束整个 App。
        signal(SIGPIPE, SIG_IGN)
        library = ServerLibrary(storage: storage)
        runtime = Runtime(helperPath: helperPath)
    }

    public func session(_ id: UUID) -> Session {
        if let existing = sessions[id] { return existing }
        let session = Session(id: id, library: library, broker: broker, runtime: runtime) { [weak self] in
            self?.sessions.values.map(\.forwards) ?? []
        }
        sessions[id] = session
        return session
    }

    public func removeServer(_ id: UUID) {
        sessions[id]?.disconnect()
        sessions[id] = nil
        library.remove(id)
        if selection == id { selection = library.servers.first?.id }
    }

    /// 界面看不见时放慢健康采样。
    public func setVisible(_ visible: Bool) {
        for session in sessions.values { session.health.interval = visible ? .seconds(3) : .seconds(20) }
    }

    /// 退出前调用：关掉全部连接，清掉临时文件。
    public func shutDown() {
        for session in sessions.values { session.disconnect() }
        library.finishSaving()
        runtime.shutDown()
    }
}
