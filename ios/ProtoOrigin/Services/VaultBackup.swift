import CryptoKit
import Foundation

struct BackupIdentity: Codable {
    var id = UUID().uuidString.lowercased()
    var recovery = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
}

enum RestoreCredential {
    case password(String)
    case recovery(Data, newPassword: String)
}

/// 桌面 .pobackup 使用双重密钥封装，清单内外必须一致。备份不携带设备身份、授权或游标。
enum VaultBackup {
    private struct RecoveryFile: Codable {
        let format: Int
        let kind: String
        let vault_id: String
        let recovery: Data
    }

    private struct PasswordWrap: Codable, Equatable {
        let format: Int
        let memory_kib: Int
        let iterations: Int
        let lanes: Int
        let salt: Data
        let body: String
    }

    struct RecoveryWrap: Codable, Equatable {
        let format: Int
        let body: String
    }

    private struct Envelope: Codable {
        let format: Int
        let id: String
        let backup_id: String
        let password_wrap: PasswordWrap
        let recovery_wrap: RecoveryWrap
        let body: String
    }

    private struct Snapshot: Codable {
        let id: String
        let backup_id: String
        let exported_at: Int64
        let password_wrap: PasswordWrap
        let recovery_wrap: RecoveryWrap
        let records: [RelayRemoteRecord]
    }

    static func recoveryFile(_ identity: BackupIdentity) throws -> Data {
        try JSONEncoder().encode(RecoveryFile(format: 1, kind: "protoorigin-recovery", vault_id: identity.id, recovery: identity.recovery))
    }

    static func export(_ payload: VaultPayload, keys: VaultKeys) throws -> Data {
        let identity = payload.backupIdentity
        let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let id = identity.id
        let backupId = UUID().uuidString.lowercased()
        let password = try PasswordWrap(format: 1, memory_kib: 65536, iterations: 3, lanes: 4, salt: keys.salt,
            body: ProtoOriginCrypto.sealWith(key32: keys.key.withUnsafeBytes { Data($0) }, vaultId: id, context: "wrap/password", plaintext: key))
        let recovery = try RecoveryWrap(format: 1, body: ProtoOriginCrypto.sealWith(
            key32: identity.recovery, vaultId: id, context: "wrap/recovery", plaintext: key))
        let all = payload.categories.map(VaultRecord.category) + payload.entries.map(VaultRecord.item)
            + payload.journal.tombstones.map(VaultRecord.deleted)
        let records = try all.map { record in
            if case .item(let item) = record { try item.validate(editing: false) }
            return try RelayRemoteRecord(id: record.id, version: payload.journal.versions[record.id] ?? 0,
                                         body: record.seal(vault: id, key: key), source: "")
        }
        let snapshot = Snapshot(id: id, backup_id: backupId, exported_at: Int64(Date().timeIntervalSince1970),
                                password_wrap: password, recovery_wrap: recovery, records: records)
        let body = try ProtoOriginCrypto.sealWith(key32: key, vaultId: id, context: "backup/\(backupId)",
                                                 plaintext: JSONEncoder().encode(snapshot))
        return try JSONEncoder().encode(Envelope(format: 1, id: id, backup_id: backupId,
                                                  password_wrap: password, recovery_wrap: recovery, body: body))
    }

    static func restore(_ data: Data, credential: RestoreCredential) throws -> (VaultPayload, VaultKeys) {
        let decoder = JSONDecoder()
        var payload = VaultPayload.empty()
        if try decoder.decode(Format.self, from: data).version != nil {
            let legacy = try EncryptedVaultEnvelope.read(data)
            let original: VaultPayload
            let keys: VaultKeys
            switch credential {
            case .password(let password):
                (original, keys) = try legacy.open(password: password)
            case .recovery(let file, let password):
                let lines = String(decoding: file, as: UTF8.self).split(whereSeparator: \.isNewline)
                guard legacy.version == 1, lines.first == "PROTOORIGIN-RECOVERY-V1",
                      let line = lines.first(where: { $0.hasPrefix("key=") }) else { throw VaultStoreError.invalidRecoveryFile }
                let hex = Array(line.dropFirst(4).utf8)
                guard hex.count == 64 else { throw VaultStoreError.invalidRecoveryFile }
                let bytes = try stride(from: 0, to: 64, by: 2).map { i in
                    guard let byte = UInt8(String(decoding: hex[i..<i+2], as: UTF8.self), radix: 16) else {
                        throw VaultStoreError.invalidRecoveryFile
                    }
                    return byte
                }
                original = try legacy.decrypt(key: SymmetricKey(data: bytes))
                keys = try .fresh(password: password)
            }
            payload.vaultName = original.vaultName
            payload.entries = original.entries
            payload.modified = original.modified
            payload.categories = original.categories
            payload.unassignedName = original.unassignedName
            return (payload, VaultKeys(key: keys.key, salt: keys.salt))
        }
        let envelope = try decoder.decode(Envelope.self, from: data)
        let wrap = envelope.password_wrap
        let id = envelope.id
        guard envelope.format == 1, UUID(uuidString: id) != nil, UUID(uuidString: envelope.backup_id) != nil,
              envelope.recovery_wrap.format == 1, wrap.format == 1, wrap.memory_kib == 65536,
              wrap.iterations == 3, wrap.lanes == 4 else { throw VaultError("不支持的备份或密码封装格式") }
        let key: Data
        let keys: VaultKeys
        switch credential {
        case .password(let password):
            let derived = try ProtoOriginCrypto.deriveKey(password: password, salt: wrap.salt)
            key = try ProtoOriginCrypto.unsealWith(key32: derived.withUnsafeBytes { Data($0) }, vaultId: id,
                                                   context: "wrap/password", bodyBase64: wrap.body)
            keys = VaultKeys(key: derived, salt: wrap.salt)
        case .recovery(let file, let password):
            let recovery = try decoder.decode(RecoveryFile.self, from: file)
            guard recovery.kind == "protoorigin-recovery", recovery.format == 1, recovery.vault_id == id else {
                throw VaultStoreError.invalidRecoveryFile
            }
            key = try ProtoOriginCrypto.unsealWith(key32: recovery.recovery, vaultId: id,
                                                   context: "wrap/recovery", bodyBase64: envelope.recovery_wrap.body)
            keys = try .fresh(password: password)
        }
        let clear = try ProtoOriginCrypto.unsealWith(key32: key, vaultId: id,
                                                     context: "backup/\(envelope.backup_id)", bodyBase64: envelope.body)
        let snapshot = try decoder.decode(Snapshot.self, from: clear)
        guard snapshot.id == id, snapshot.backup_id == envelope.backup_id, snapshot.password_wrap == wrap,
              snapshot.recovery_wrap == envelope.recovery_wrap else { throw VaultError("快照封装已被替换") }
        var ids = Set<String>()
        for remote in snapshot.records {
            guard remote.version >= 0, ids.insert(remote.id).inserted else { throw VaultError("快照记录清单无效") }
            payload.apply(try remote.open(vault: id, key: key))
        }
        payload.vaultName = "恢复的保险库"
        return (payload, keys)
    }

    private struct Format: Decodable { let version: Int? }
}
