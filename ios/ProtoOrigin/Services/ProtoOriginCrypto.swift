import CryptoKit
import Foundation

/// 所有跨端密文均由桌面共用的 Rust 库生成。固定长度输入在进入 C 接口时确定边界。
enum ProtoOriginCrypto {
    private static func take(_ buffer: POBuffer) throws -> Data {
        guard let data = buffer.data else { throw VaultStoreError.invalidPasswordOrCorrupted }
        defer { po_free(buffer) }
        return Data(bytes: data, count: buffer.len)
    }

    static func deriveKey(password: String, salt: Data) throws -> SymmetricKey {
        guard salt.count == 16, !password.isEmpty else { throw VaultStoreError.invalidPasswordOrCorrupted }
        let bytes = Array(password.utf8)
        return try SymmetricKey(data: take(po_argon2id(bytes, bytes.count, Array(salt))))
    }

    static func sealWith(key32: Data, vaultId: String, context: String, plaintext: Data) throws -> String {
        guard key32.count == 32 else { throw VaultStoreError.invalidPasswordOrCorrupted }
        let encoded = try take(po_record(Array(key32), vaultId, context, Array(plaintext), plaintext.count, true))
        return String(decoding: encoded, as: UTF8.self)
    }

    static func unsealWith(key32: Data, vaultId: String, context: String, bodyBase64: String) throws -> Data {
        guard key32.count == 32 else { throw VaultStoreError.invalidPasswordOrCorrupted }
        let encoded = Array(bodyBase64.utf8)
        return try take(po_record(Array(key32), vaultId, context, encoded, encoded.count, false))
    }

    static func sealCryptoBox(_ message: Data, recipient: Curve25519.KeyAgreement.PublicKey) throws -> Data {
        try take(po_box(Array(recipient.rawRepresentation), Array(message), message.count, true))
    }

    static func unsealCryptoBox(sealed: Data, recipientPrivateKey: Curve25519.KeyAgreement.PrivateKey) throws -> Data {
        try take(po_box(Array(recipientPrivateKey.rawRepresentation), Array(sealed), sealed.count, false))
    }
}
