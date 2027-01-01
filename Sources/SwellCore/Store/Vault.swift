import Foundation

/// 存进加密文件里的全部内容。
public struct SwellConfig: Codable, Equatable, Sendable {
    public var servers: [Server] = []
    public var fontSize: Double = 13
    /// 后来加的都是可选的，这样读得了旧配置。
    public var folders: [Folder]?
    public var preferences: Preferences?
    /// 没传完的文件，按服务器分。
    public var unfinished: [UUID: [TransferTicket]]?
    public init() {}
}

/// 保管加密密钥的地方。正式版是登录钥匙串，测试里是内存。
public protocol KeyStore: Sendable {
    /// 没有密钥时返回 nil。
    func read() throws -> Data?
    func create() throws -> Data
}

public struct VaultError: LocalizedError, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

#if canImport(CryptoKit)
import CryptoKit

/// `~/.config/swell/config.vault`：整份配置用 AES-256-GCM 加密，密钥在登录钥匙串里，
/// 而登录钥匙串由这台 Mac 的登录密码保护。
public struct Vault: Sendable {
    private struct Envelope: Codable {
        var format = "swell-vault"
        var version = 1
        var cipher = "AES-256-GCM"
        var sealed: Data
    }

    public let url: URL
    let keys: any KeyStore

    public init(url: URL, keys: any KeyStore) {
        self.url = url
        self.keys = keys
    }

    /// 文件不存在时返回空配置；文件在但打不开时抛错，绝不当成空配置处理，否则下次保存就把它覆盖了。
    public func load() throws -> SwellConfig {
        guard FileManager.default.fileExists(atPath: url.path) else { return SwellConfig() }
        let envelope: Envelope
        do {
            envelope = try JSONDecoder().decode(Envelope.self, from: Data(contentsOf: url))
        } catch {
            throw VaultError(tr("配置文件读不出来，可能已经损坏。"))
        }
        guard envelope.version == 1 else { throw VaultError(tr("配置文件来自更新版本的 Swell，请先升级。")) }
        guard let key = try keys.read() else {
            throw VaultError(tr("钥匙串里没有这份配置的密钥。它可能来自另一台 Mac，或者密钥被删掉了。"))
        }
        do {
            let box = try AES.GCM.SealedBox(combined: envelope.sealed)
            let plain = try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: Self.label)
            return try JSONDecoder().decode(SwellConfig.self, from: plain)
        } catch {
            throw VaultError(tr("钥匙串里的密钥打不开这份配置。它可能来自另一台 Mac。"))
        }
    }

    public func save(_ config: SwellConfig) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let key = try keys.read() ?? keys.create()
        let plain = try JSONEncoder().encode(config)
        guard let sealed = try AES.GCM.seal(plain, using: SymmetricKey(data: key), authenticating: Self.label).combined
        else { throw VaultError(tr("加密失败。")) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(Envelope(sealed: sealed)).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// 把打不开的旧文件改名留着，返回新名字。
    func setAside() throws -> URL {
        let stamp = Int(Date().timeIntervalSince1970)
        let target = url.deletingLastPathComponent().appendingPathComponent("config.locked-\(stamp).vault")
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    private static let label = Data("swell-vault-1".utf8)
}

/// 登录钥匙串里的一条 256 位随机密钥。不同步到 iCloud。
public struct KeychainKeyStore: KeyStore {
    let service: String
    public init(service: String) { self.service = service }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "vault-key"]
    }

    public func read() throws -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        default: throw Self.error(status)
        }
    }

    public func create() throws -> Data {
        let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        var item = query
        item[kSecValueData as String] = key
        item[kSecAttrLabel as String] = "Swell configuration key"
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw Self.error(status) }
        return key
    }

    private static func error(_ status: OSStatus) -> VaultError {
        if status == errSecUserCanceled || status == errSecAuthFailed {
            return VaultError(tr("没有得到钥匙串的允许，配置还锁着。"))
        }
        let reason = SecCopyErrorMessageString(status, nil) as String? ?? tr("错误 {0}", status)
        return VaultError(tr("钥匙串出了问题：{0}", reason))
    }
}
#endif
