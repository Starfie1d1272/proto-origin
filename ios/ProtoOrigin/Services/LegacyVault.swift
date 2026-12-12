import Foundation

/// v1 以名称关联本地分类，远端分类已有 ID。只在旧版解密后转换一次。
struct LegacyVault: Decodable {
    private let vaultName: String
    private let entries: [Entry]
    private let folders: [String]
    private let categoryIdToName: [String: String]?
    private let devices: [SyncDevice]
    private let auditLogs: [AuditLogEntry]
    private let relayEndpoint: String
    private let trustedRelayCertSHA256: String?
    private let syncSession: SyncSession?
    private let activePairing: ActivePairingState?
    private let pushContinuityEnabled, remoteApprovalEnabled: Bool
    private let idleLockMinutes, clipboardClearSeconds, trashRetentionDays: Int

    private struct Entry: Decodable {
        let id: UUID
        let templateId: String
        let title: String
        let folder: String
        let fields: [String: String]
        let notes: String
        let updatedAt: Date
        let deletedAt: Date?
        let categoryId: String?
        let fieldIdMap: [String: String]?
    }

    func migrate() throws -> VaultPayload {
        let map = categoryIdToName ?? [:]
        var payload = VaultPayload(vaultName: vaultName, entries: [], devices: devices, auditLogs: auditLogs,
            relayEndpoint: relayEndpoint, trustedRelayCertSHA256: trustedRelayCertSHA256,
            syncSession: syncSession, activePairing: activePairing, pushContinuityEnabled: pushContinuityEnabled,
            remoteApprovalEnabled: remoteApprovalEnabled, idleLockMinutes: idleLockMinutes,
            clipboardClearSeconds: clipboardClearSeconds, trashRetentionDays: trashRetentionDays)
        payload.categories = map.map { VaultCategory(id: $0.key, name: $0.value) }
        for name in folders where name != "未分类" && !map.values.contains(name) && map[name] == nil {
            try payload.saveCategory(id: nil, name: name)
        }
        for old in entries {
            guard let template = TemplateDefinition.catalog.first(where: { $0.id == old.templateId }) else {
                throw VaultError("旧版条目模板无法识别")
            }
            var item = VaultEntry.draft(template)
            item.id = old.id.uuidString.lowercased()
            item.name = old.title
            item.notes = old.notes
            item.category = old.categoryId ?? payload.categories.first { $0.name == old.folder }?.id
            item.trashed = old.deletedAt != nil
            item.trashed_at = old.deletedAt.map { Int64($0.timeIntervalSince1970) }
            for (i, definition) in template.fields.enumerated() {
                item.fields[i].value = old.fields[definition.key] ?? item.fields[i].value
                if let id = old.fieldIdMap?[definition.key], template.tag != nil, UUID(uuidString: id) != nil {
                    item.fields[i] = VaultField(id: id, label: definition.label[0], mode: definition.mode, value: item.fields[i].value)
                }
            }
            for (key, value) in old.fields where !template.fields.contains(where: { $0.key == key }) {
                let id = old.fieldIdMap?[key] ?? key
                item.fields.append(VaultField(id: UUID(uuidString: id) == nil ? UUID().uuidString.lowercased() : id,
                                              label: key, mode: "secret", value: value))
            }
            payload.entries.append(item)
            payload.modified[item.id] = old.updatedAt
            payload.journal.dirty.insert(item.id)
        }
        // 重新拉取旧客户端未保留的分类版本及字段元数据，不覆盖待上传的本机修改。
        if payload.syncSession != nil {
            guard let endpoint = RelaySyncService.normalizeRelayURL(payload.relayEndpoint) else {
                throw VaultError("旧版同步地址无效，请使用离线恢复")
            }
            payload.relayEndpoint = endpoint
            payload.syncSession?.cursor = ""
        }
        return payload
    }
}
