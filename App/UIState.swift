import AppKit
import Observation
import SwellCore
import SwiftUI

/// 只属于界面的状态：哪个面板开着、正在编辑谁。和连接、文件这些逻辑无关。
@MainActor @Observable
final class UIState {
    enum Panel: String { case files, forwards, health }

    struct Confirmation {
        var title: String
        var message: String
        var action: String
        var perform: () -> Void
    }

    /// 新建或改名的文件夹。`server`：建好之后把这台放进去。
    struct FolderNaming {
        var id: UUID?
        var parentID: UUID?
        var name = ""
        var server: UUID?
    }

    var panel: Panel?
    var editing: Server?
    var confirmation: Confirmation?
    var naming: FolderNaming?
    /// 正要删掉的那一行。列表据此给它单独的退场。
    private(set) var leaving: UUID?
    /// 每台服务器正在填的转发规则；没有在填就没有。
    var forwardDrafts: [UUID: ForwardDraft] = [:]

    func toggle(_ target: Panel) { panel = panel == target ? nil : target }

    /// 退场用的是这一行最后一次画时的样子，所以先记下是谁，下一拍再删。
    func remove(_ id: UUID, _ perform: @escaping @MainActor () -> Void) {
        leaving = id
        DispatchQueue.main.async { withAnimation(Motion.bubbleY) { perform() } }
    }
}

extension Workspace {
    var selectedServer: Server? { library.server(selection) }
    var selectedSession: Session? { selectedServer.map { session($0.id) } }
}

extension HealthLevel {
    var title: String {
        switch self {
        case .calm: tr("平稳")
        case .busy: tr("繁忙")
        case .strained: tr("吃紧")
        }
    }
    /// 颜色之外还有形状，色弱时也分得清。
    var symbol: String {
        let signs = Themes.current.signs
        return switch self {
        case .calm: signs.calm
        case .busy: signs.busy
        case .strained: signs.strained
        }
    }
}

extension HealthMetric {
    var title: String {
        switch self {
        case .cpu: "CPU"
        case .memory: tr("内存")
        case .disk: tr("磁盘")
        }
    }

    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        }
    }
}

enum Format {
    static func percent(_ value: Double?) -> String { value.map { "\(Int(($0 * 100).rounded()))%" } ?? "–" }

    static func bytes(_ value: Int64) -> String {
        value.formatted(.byteCount(style: .file, spellsOutZero: false).locale(Localization.shared.language.locale))
    }

    static func memory(_ value: Int64) -> String {
        value.formatted(.byteCount(style: .memory, spellsOutZero: false).locale(Localization.shared.language.locale))
    }

    static func speed(_ value: Double?) -> String { value.map { bytes(Int64($0)) + "/s" } ?? "–" }

    static func latency(_ value: Double?) -> String { value.map { "\(max(1, Int(($0 * 1000).rounded()))) ms" } ?? "–" }

    static func duration(_ seconds: Double?) -> String {
        guard let seconds else { return "–" }
        let hours = Int(seconds) / 3600
        if hours >= 24 { return tr("{0} 天 {1} 小时", hours / 24, hours % 24) }
        if hours == 0 { return tr("{0} 分钟", Int(seconds) / 60) }
        return tr("{0} 小时 {1} 分", hours, Int(seconds) / 60 % 60)
    }

    static func date(_ value: Date?) -> String {
        guard let value else { return "" }
        let sameYear = Calendar.current.isDate(value, equalTo: .now, toGranularity: .year)
        let style = Date.FormatStyle(locale: Localization.shared.language.locale)
        return value.formatted(
            sameYear ? style.month(.twoDigits).day(.twoDigits).hour().minute() : style.year().month(.twoDigits).day(.twoDigits))
    }
}
