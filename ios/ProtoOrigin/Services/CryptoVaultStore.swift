import CryptoKit
import Foundation

enum VaultStoreError: LocalizedError {
    case invalidPasswordOrCorrupted
    case invalidRecoveryFile

    var errorDescription: String? {
        switch self {
        case .invalidPasswordOrCorrupted: return "密码错误或密文完整性校验失败"
        case .invalidRecoveryFile: return "恢复凭据无效或与备份不匹配"
        }
    }
}

struct VaultKeys {
    let key: SymmetricKey
    let salt: Data
    var wrapped: Data?

    static func fresh(password: String) throws -> VaultKeys {
        guard password.count >= 4 else { throw VaultError("主密码至少需要 4 个字符") }
        let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        return try VaultKeys(key: ProtoOriginCrypto.deriveKey(password: password, salt: salt), salt: salt)
    }

    mutating func wrap(using wrappingKey: SymmetricKey) throws {
        wrapped = try ChaChaPoly.seal(key.withUnsafeBytes { Data($0) }, using: wrappingKey).combined
    }
}

struct EncryptedVaultEnvelope: Codable {
    let version: Int
    let saltBase64: Data
    let sealedPayloadBase64: Data
    let bioWrappedVaultKeyBase64: Data?

    static func read(_ data: Data) throws -> Self {
        let envelope = try JSONDecoder().decode(Self.self, from: data)
        guard [1, 2].contains(envelope.version) else { throw VaultError("不支持的本地保险库版本") }
        return envelope
    }

    func open(password: String) throws -> (VaultPayload, VaultKeys) {
        if version == 1 {
            // 旧库只在主密码验证成功后迁移。原版本手动输入密码时会去掉首尾空白。
            let original = password.trimmingCharacters(in: .whitespacesAndNewlines)
            var digest = Data(SHA256.hash(data: saltBase64 + Data(original.utf8)))
            for _ in 0..<2048 { digest = Data(SHA256.hash(data: digest + saltBase64)) }
            let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: digest), salt: saltBase64,
                                            info: Data("protoorigin-ios-vault-v1".utf8), outputByteCount: 32)
            let payload = try decrypt(key: key)
            return (payload, try .fresh(password: original))
        }
        let key = try ProtoOriginCrypto.deriveKey(password: password, salt: saltBase64)
        return (try decrypt(key: key), VaultKeys(key: key, salt: saltBase64, wrapped: bioWrappedVaultKeyBase64))
    }

    func open(wrappingKey: SymmetricKey) throws -> (VaultPayload, VaultKeys) {
        guard version == 2, let wrapped = bioWrappedVaultKeyBase64 else { throw VaultError("请使用主密码解锁") }
        let key = try SymmetricKey(data: ChaChaPoly.open(ChaChaPoly.SealedBox(combined: wrapped), using: wrappingKey))
        return (try decrypt(key: key), VaultKeys(key: key, salt: saltBase64, wrapped: wrapped))
    }

    func decrypt(key: SymmetricKey) throws -> VaultPayload {
        guard let clear = try? ChaChaPoly.open(ChaChaPoly.SealedBox(combined: sealedPayloadBase64), using: key) else {
            throw VaultStoreError.invalidPasswordOrCorrupted
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if version == 1 { return try decoder.decode(LegacyVault.self, from: clear).migrate() }
        return try decoder.decode(VaultPayload.self, from: clear)
    }
}

/// 库名只保存在密文中。锁屏用文件标识区分库，旧版 primary-vault 路径保持不变。
struct CryptoVaultStore {
    let storageDirectory: URL
    var id: String
    var vaultFileURL: URL { storageDirectory.appendingPathComponent(id).appendingPathExtension("poenc") }
    var hasExistingVault: Bool { FileManager.default.fileExists(atPath: vaultFileURL.path) }

    init(storageDirectory: URL? = nil, id: String = "primary-vault") {
        self.storageDirectory = storageDirectory ?? URL.applicationSupportDirectory.appending(path: "ProtoOrigin", directoryHint: .isDirectory)
        self.id = id
    }

    func vaultIDs() throws -> [String] {
        guard FileManager.default.fileExists(atPath: storageDirectory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: storageDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "poenc" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .filter { $0 == "primary-vault" || UUID(uuidString: $0) != nil }
            .sorted()
    }

    func load() throws -> EncryptedVaultEnvelope {
        try .read(Data(contentsOf: vaultFileURL))
    }

    func save(payload: VaultPayload, keys: VaultKeys) throws {
        var dir = storageDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let sealed = try ChaChaPoly.seal(encoder.encode(payload), using: keys.key)
        let envelope = EncryptedVaultEnvelope(version: 2, saltBase64: keys.salt, sealedPayloadBase64: sealed.combined,
                                              bioWrappedVaultKeyBase64: keys.wrapped)
        try encoder.encode(envelope).write(to: vaultFileURL, options: [.atomic, .completeFileProtection])
    }
}
