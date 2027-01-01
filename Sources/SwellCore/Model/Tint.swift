import Foundation

/// 服务器的颜色。核心层只记住选了哪种，具体色值由界面决定。
public enum Tint: String, Codable, CaseIterable, Identifiable, Sendable {
    case stream, sky, wisteria, berry, ember, moss
    public var id: String { rawValue }

    /// 新建服务器时先给还没用过的颜色，让相邻的几台一眼分得开。
    public static func suggestion(for servers: [Server]) -> Tint {
        let counts = Dictionary(grouping: servers, by: \.water).mapValues(\.count)
        return allCases.min { counts[$0, default: 0] < counts[$1, default: 0] } ?? .stream
    }
}

extension Server {
    /// 实际显示的颜色。旧配置里没有这一项时，按编号固定分一种，每次打开都一样。
    public var water: Tint {
        tint ?? Tint.allCases[Int(id.uuid.0) % Tint.allCases.count]
    }
}
