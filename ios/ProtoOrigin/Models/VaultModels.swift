import Foundation

enum TemplateGroup: String, Codable, CaseIterable, Identifiable {
    case account
    case developer
    case personal
    case records

    var id: String { rawValue }
}

struct TemplateField: Codable, Hashable, Identifiable {
    let slot: String?
    let key: String
    let label: [String]
    let mode: String
    let placeholder: [String]?
    let lines: Int?
    let mono: Bool?

    var id: String { key }
    var isSecret: Bool { mode == "secret" }
    var isMultiline: Bool { (lines ?? 1) > 1 }
    var isMonospace: Bool { mono ?? false }

    func localizedLabel(_ lang: AppLanguage) -> String {
        lang == .en ? (label.last ?? key) : (label.first ?? key)
    }

    func localizedPlaceholder(_ lang: AppLanguage) -> String {
        guard let placeholder else { return "" }
        return lang == .en ? (placeholder.last ?? "") : (placeholder.first ?? "")
    }
}

struct TemplateDefinition: Codable, Hashable, Identifiable {
    let id: String
    let tag: String?
    let label: [String]
    let group: TemplateGroup
    let icon: String
    let description: [String]
    let nameExample: [String]
    let keywords: String
    let fields: [TemplateField]
    let required: [[String]]

    static let catalog: [TemplateDefinition] = {
        do {
            guard let url = Bundle.main.url(forResource: "templates", withExtension: "json") else {
                throw VaultError("缺少模板资源")
            }
            return try JSONDecoder().decode([TemplateDefinition].self, from: Data(contentsOf: url))
        } catch {
            preconditionFailure("应用内置模板无法加载：\(error)")
        }
    }()

    func localizedLabel(_ lang: AppLanguage) -> String {
        lang == .en ? (label.last ?? id) : (label.first ?? id)
    }

    func localizedDescription(_ lang: AppLanguage) -> String {
        lang == .en ? (description.last ?? "") : (description.first ?? "")
    }

    func localizedExample(_ lang: AppLanguage) -> String {
        lang == .en ? (nameExample.last ?? "") : (nameExample.first ?? "")
    }
}

struct VaultCategory: Codable, Identifiable, Equatable {
    static let unassigned = "uncategorized"
    let id: String
    var name: String
    var deleted: Bool = false
}

struct VaultField: Codable, Identifiable, Hashable {
    let id: String
    var label: String
    var mode: String
    var value: String?

    // 带标签的模板以 UUID v8 的 tag 和 slot 标识字段，名称可以被用户修改。
    var role: (template: TemplateDefinition, field: TemplateField)? {
        guard let uuid = UUID(uuidString: id)?.uuid, uuid.6 >> 4 == 8, uuid.8 & 0xc0 == 0x80 else { return nil }
        let tag = String(format: "%02x%02x", uuid.4, uuid.5)
        let slot = String(format: "%01x%02x", uuid.6 & 15, uuid.7)
        guard let template = TemplateDefinition.catalog.first(where: { $0.tag == tag }),
              let field = template.fields.first(where: { $0.slot == slot }) else { return nil }
        return (template, field)
    }

    var isSecret: Bool { mode == "secret" || role?.field.isSecret == true }
}

struct VaultEntry: Codable, Identifiable, Hashable {
    var id = UUID().uuidString.lowercased()
    var kind: String
    var name: String
    var alias: String?
    var notes: String?
    var category: String?
    var expires: Int64?
    var trashed = false
    var trashed_at: Int64?
    var fields: [VaultField]

    var templateId: String {
        guard kind == "custom" else { return kind }
        let families = Set(fields.compactMap { $0.role?.template.id })
        if families.count == 1, let family = families.first { return family }
        return "custom"
    }

    var totpSecret: String? {
        guard templateId == "totp" else { return nil }
        return fields.first { $0.role?.field.key == "seed" }?.value
    }

    func loginClipboardText(_ lang: AppLanguage) -> String? {
        guard kind == "login", !trashed,
              let username = fields.first(where: { $0.id == "username" })?.value, !username.isEmpty,
              let password = fields.first(where: { $0.id == "password" })?.value, !password.isEmpty else { return nil }
        return lang == .en ? "Username: \(username)\nPassword: \(password)" : "账号：\(username)\n密码：\(password)"
    }

    var deletedAt: Date? { trashed_at.map { Date(timeIntervalSince1970: TimeInterval($0)) } }

    static func draft(_ template: TemplateDefinition) -> VaultEntry {
        let fields = template.fields.map { field in
            var id = field.key
            if let tag = template.tag, let slot = field.slot {
                let raw = UUID().uuidString.lowercased()
                id = raw.prefix(9) + tag + "-8" + slot + raw.dropFirst(18)
            }
            return VaultField(id: id, label: field.label[0], mode: field.mode, value: template.tag == nil ? nil : "")
        }
        return VaultEntry(kind: template.tag == nil ? template.id : "custom", name: "", fields: fields)
    }
}

struct SyncSession: Codable, Equatable {
    enum CodingKeys: String, CodingKey {
        case deviceId, token, vaultId, epoch, cursor, approverFingerprint, peerName, recoveryWrap
        case signingKey = "signPrivateKeyBase64"
        case boxKey = "boxPrivateKeyBase64"
        case vaultKey = "vaultKeyBase64"
    }
    var deviceId: String
    var signingKey: Data
    var boxKey: Data
    var token: String
    var vaultId: String
    var vaultKey: Data
    var epoch: String
    var cursor: String
    var approverFingerprint: String?
    var peerName: String?
    var recoveryWrap: VaultBackup.RecoveryWrap?
}

struct ActivePairingState: Codable, Equatable {
    enum CodingKeys: String, CodingKey {
        case deviceId, startOp, claimOp, relayURL, epoch, vaultId, expiresAt, expectedApproverFP, peerName
        case signingKey = "signPrivateKeyBase64"
        case boxKey = "boxPrivateKeyBase64"
    }
    var deviceId: String
    var signingKey: Data
    var boxKey: Data
    var startOp: String
    var claimOp: String
    var relayURL: String
    var epoch: String
    var vaultId: String
    var expiresAt: Int64
    var expectedApproverFP: String
    var peerName: String
}

struct SyncDevice: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var role: String
    var fingerprint: String
    var lastSeenLabel: String
    var isCurrentDevice: Bool
    var signingPublicKey: Data?
    var boxPublicKey: Data?
}

struct AuditLogEntry: Codable, Identifiable, Hashable {
    var id: UUID
    var timestamp: Date
    var actionCode: String
}

enum AppThemeMode: String, Codable, CaseIterable, Identifiable {
    case system, dark, light
    var id: String { rawValue }
}

enum AppLanguage: String, Codable, CaseIterable, Identifiable {
    case zhCN = "zh-CN"
    case en = "en"
    case terra = "terra"

    var id: String { rawValue }
}

struct VaultPayload: Codable {
    var vaultName: String
    var entries: [VaultEntry]
    var categories: [VaultCategory] = []
    var unassignedName = "未分类"
    var journal = SyncJournal()
    var modified: [String: Date] = [:]
    var backupIdentity = BackupIdentity()
    var devices: [SyncDevice]
    var auditLogs: [AuditLogEntry]
    var relayEndpoint: String
    var trustedRelayCertSHA256: String?
    var syncSession: SyncSession?
    var activePairing: ActivePairingState?
    var pushContinuityEnabled: Bool
    var remoteApprovalEnabled: Bool
    var idleLockMinutes: Int
    var clipboardClearSeconds: Int
    var trashRetentionDays: Int

    var visibleCategories: [VaultCategory] {
        [VaultCategory(id: VaultCategory.unassigned, name: unassignedName)] + categories.filter { !$0.deleted }
    }

    func visibleCategoryID(_ id: String?) -> String {
        categories.first { $0.id == id && !$0.deleted }?.id ?? VaultCategory.unassigned
    }

    func categoryName(_ id: String?) -> String {
        categories.first { $0.id == id && !$0.deleted }?.name ?? unassignedName
    }

    mutating func saveCategory(id: String?, name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.unicodeScalars.count <= 100, !name.isEmpty || id == VaultCategory.unassigned else {
            throw VaultError("分类名称需为 1 到 100 个字符")
        }
        if id == VaultCategory.unassigned {
            unassignedName = name.isEmpty ? "未分类" : name
            return
        }
        let category = VaultCategory(id: id ?? UUID().uuidString.lowercased(), name: name)
        if let id {
            guard let index = categories.firstIndex(where: { $0.id == id && !$0.deleted }) else {
                throw VaultError("分类已删除")
            }
            categories[index] = category
        } else {
            categories.append(category)
        }
        journal.dirty.insert(category.id)
    }

    mutating func deleteCategory(_ id: String) throws {
        guard let index = categories.firstIndex(where: { $0.id == id && !$0.deleted }) else {
            throw VaultError("该分类不能删除")
        }
        categories[index].deleted = true
        journal.dirty.insert(id)
        // 回收站条目也清除旧关联，避免还原时重新带回已删除的分类。
        for i in entries.indices where entries[i].category == id {
            entries[i].category = nil
            journal.dirty.insert(entries[i].id)
        }
    }
}

struct VaultError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

extension VaultPayload {
    static func empty() -> Self {
        let current = SyncDevice(id: UUID(), name: "本机", role: "本机", fingerprint: "",
                                 lastSeenLabel: "尚未配对", isCurrentDevice: true)
        return VaultPayload(vaultName: "主保险库", entries: [], devices: [current], auditLogs: [],
                            relayEndpoint: "", pushContinuityEnabled: true, remoteApprovalEnabled: true,
                            idleLockMinutes: 5, clipboardClearSeconds: 30, trashRetentionDays: 30)
    }

    mutating func log(_ action: String) {
        auditLogs.insert(AuditLogEntry(id: UUID(), timestamp: Date(), actionCode: action), at: 0)
        if auditLogs.count > 200 { auditLogs.removeSubrange(200...) }
    }

    mutating func purgeExpiredTrash() {
        let cutoff = Date().addingTimeInterval(-TimeInterval(trashRetentionDays) * 86_400)
        let expired = Set(entries.filter { $0.trashed && ($0.deletedAt ?? .distantFuture) <= cutoff }.map(\.id))
        if !expired.isEmpty {
            purge(expired)
            log("AUTO_PURGE_TRASH")
        }
    }
}
