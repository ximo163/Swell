import Foundation

/// ssh 需要密码或确认时，会启动 swell-helper；它把问题原样转给 App，再把回答交还给 ssh。
/// 密码只经过这条本机套接字，不出现在命令行、环境变量和磁盘上。
struct AskRequest: Codable {
    enum Kind: String, Codable { case ssh, proxy }
    var token: String
    /// 是哪一跳在问。
    var hop: String
    var kind: Kind
    var prompt: String
}

struct AskReply: Codable {
    var ok: Bool
    var user = ""
    var value = ""
    static let refused = AskReply(ok: false)
}

/// ssh 的提问分成几类，决定能不能用存好的密码、界面怎么问。
enum AskPrompt: Equatable {
    case hostKey(algorithm: String, fingerprint: String)
    case passphrase
    case password
    /// 动态验证码之类，原样问用户。
    case other(String)

    init(_ prompt: String) {
        let lower = prompt.lowercased()
        if lower.contains("(yes/no") {
            let type = prompt.firstMatch(of: /(\S+) key fingerprint/).map { String($0.1) } ?? ""
            let print = prompt.firstMatch(of: /(SHA256:[A-Za-z0-9+\/=]+|MD5:[0-9a-f:]+)/).map { String($0.1) } ?? ""
            self = .hostKey(algorithm: type, fingerprint: print)
        } else if lower.contains("enter passphrase for") {
            self = .passphrase
        } else if lower.contains("password") || prompt.contains("\u{5BC6}\u{7801}"), !lower.contains("one-time"), !lower.contains("new password") {
            self = .password
        } else {
            self = .other(prompt.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
