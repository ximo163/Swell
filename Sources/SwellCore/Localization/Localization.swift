import Foundation
import Observation

public enum Language: String, CaseIterable, Identifiable, Sendable {
    /// 源语言：代码里的原文就是它。
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case english = "en"

    public var id: String { rawValue }

    /// 用这种语言写的自己的名字，不翻译。
    public var ownName: String {
        switch self {
        case .simplifiedChinese: "简体中文"
        case .traditionalChinese: "繁體中文"
        case .english: "English"
        }
    }

    public var locale: Locale { Locale(identifier: rawValue) }

    /// 原文 → 译文。加一种语言：加一个 case、一张表，测试会列出漏掉的条目。
    var table: [String: String] {
        switch self {
        case .simplifiedChinese: [:]
        case .traditionalChinese: Strings.traditionalChinese
        case .english: Strings.english
        }
    }

    /// 按系统的语言偏好顺序挑第一种支持的，都不支持时用英文。
    public static func preferred(_ identifiers: [String]) -> Language {
        for identifier in identifiers {
            let lower = identifier.lowercased().replacingOccurrences(of: "_", with: "-")
            if lower.hasPrefix("zh") {
                let isTraditional = ["hant", "-tw", "-hk", "-mo"].contains { lower.contains($0) } && !lower.contains("hans")
                return isTraditional ? .traditionalChinese : .simplifiedChinese
            }
            if lower.hasPrefix("en") { return .english }
        }
        return .english
    }
}

/// 当前语言。界面在绘制时读到它，切换后会自动重画。
@Observable
public final class Localization: @unchecked Sendable {
    public static let shared = Localization()
    /// 只在主线程上改。
    public var language = Language.preferred(Locale.preferredLanguages)
}

/// 翻译一句话。`key` 是简体原文，`{0}`、`{1}` 依次换成参数。
public func tr(_ key: String, _ arguments: CustomStringConvertible...) -> String {
    tr(key, arguments: arguments.map(\.description))
}

func tr(_ key: String, arguments: [String]) -> String {
    var text = Localization.shared.language.table[key] ?? key
    for (index, argument) in arguments.enumerated() { text = text.replacingOccurrences(of: "{\(index)}", with: argument) }
    return text
}
