import Foundation

/// 给用户看的失败原因：说清发生了什么、可以怎么办。
public struct SSHFailure: LocalizedError, Equatable, Sendable {
    public let message: String
    /// 没认出原因，只是转述了 ssh 的话。
    let isGeneric: Bool

    public init(_ message: String, isGeneric: Bool = false) {
        self.message = message
        self.isGeneric = isGeneric
    }

    public var errorDescription: String? { message }

    /// 从 ssh 的错误输出里认出常见情况，认不出就原样给出最后一行。
    static func explain(_ output: String) -> SSHFailure {
        // 连上之后，某条端口转发的目标连不上也会写在这里（channel 3: open failed: … Connection refused），
        // 那不是这条连接断开的原因。
        let aside = ["channel ", "channel_", "bind ", "bind: ", "connect_to ", "mux_"]
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in !line.isEmpty && !aside.contains { line.hasPrefix($0) } }
        // 代理出的问题，辅助程序已经说清楚了。
        if let own = lines.compactMap({ SocketError(line: $0) }).last { return SSHFailure(own.localizedDescription) }

        let known: [(String, String)] = [
            (
                "REMOTE HOST IDENTIFICATION HAS CHANGED",
                tr("服务器的指纹和上次不一样，已停止连接。如果确认是重装过系统，在本机终端运行 ssh-keygen -R 加服务器地址，然后重新连接；否则可能有人在冒充它。")
            ),
            ("Host key verification failed", tr("没有信任这台服务器的指纹，连接已停止。")),
            ("UNPROTECTED PRIVATE KEY FILE", tr("密钥文件的权限太宽，ssh 不肯使用。在本机终端对它运行 chmod 600。")),
            ("invalid format", tr("密钥文件的格式不对，或者选成了公钥（.pub）。")),
            ("Too many authentication failures", tr("尝试的密钥太多，被服务器拒绝了。请在登录方式里指定一个密钥，或改用密码。")),
            ("Permission denied", tr("服务器拒绝了登录。请检查用户名，以及密码或密钥。")),
            ("Could not resolve hostname", tr("找不到这个地址，请检查有没有写错。")),
            ("nodename nor servname provided", tr("找不到这个地址，请检查有没有写错。")),
            ("Connection refused", tr("服务器在，但这个端口没有 SSH 服务。请检查端口。")),
            ("timed out", tr("连接超时。请检查地址、网络，或是否需要代理。")),
            ("No route to host", tr("到不了这台服务器。请检查网络，或是否需要代理。")),
            ("Network is unreachable", tr("本机现在没有可用的网络。")),
            ("no matching host key type", tr("服务器只支持已经过时的加密方式，系统自带的 ssh 默认不接受。")),
            ("no matching key exchange method", tr("服务器只支持已经过时的加密方式，系统自带的 ssh 默认不接受。")),
        ]
        let text = lines.joined(separator: "\n")
        for (needle, message) in known where text.contains(needle) { return SSHFailure(message) }
        return SSHFailure(lines.last.map { tr("连接失败：{0}", $0) } ?? tr("连接失败，ssh 没有给出原因。"), isGeneric: true)
    }
}
