import Foundation

/// 与桌面 Record 共用同一份条目结构。备份和中继都在解密入口核对记录身份。
enum VaultRecord: Codable, Equatable {
    case item(VaultEntry)
    case category(VaultCategory)
    case deleted(String)

    private enum Keys: CodingKey { case type, data }
    private enum Kind: String, Codable { case item, category, deleted }
    private struct Tombstone: Codable { let id: String }

    var id: String {
        switch self {
        case .item(let item): item.id
        case .category(let category): category.id
        case .deleted(let id): id
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        switch try container.decode(Kind.self, forKey: .type) {
        case .item: self = .item(try container.decode(VaultEntry.self, forKey: .data))
        case .category: self = .category(try container.decode(VaultCategory.self, forKey: .data))
        case .deleted: self = .deleted(try container.decode(Tombstone.self, forKey: .data).id)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        switch self {
        case .item(let entry):
            try container.encode(Kind.item, forKey: .type)
            try container.encode(entry, forKey: .data)
        case .category(let category):
            try container.encode(Kind.category, forKey: .type)
            try container.encode(category, forKey: .data)
        case .deleted(let id):
            try container.encode(Kind.deleted, forKey: .type)
            try container.encode(Tombstone(id: id), forKey: .data)
        }
    }

    func seal(vault: String, key: Data) throws -> String {
        try ProtoOriginCrypto.sealWith(key32: key, vaultId: vault, context: "record/\(id)", plaintext: JSONEncoder().encode(self))
    }
}

extension VaultEntry {
    func validate(editing: Bool) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw VaultError("请输入条目名称") }
        guard category.map({ UUID(uuidString: $0) != nil }) ?? true,
              let template = TemplateDefinition.catalog.first(where: { $0.id == templateId }),
              Set(fields.map(\.id)).count == fields.count else { throw VaultError("分类、模板或字段标识无效") }
        if kind == "custom" {
            guard !fields.isEmpty, fields.allSatisfy({
                UUID(uuidString: $0.id) != nil && !$0.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                ["secret", "text", "multiline"].contains($0.mode) && $0.value != nil
            }) else { throw VaultError("请添加字段并填写字段名称") }
            // 桌面允许旧版自定义条目缺少模板角色。编辑时才要求补齐。
            if !editing { return }
        } else {
            guard template.tag == nil, fields.count == template.fields.count, fields.allSatisfy({ f in
                template.fields.contains { $0.key == f.id && $0.mode == f.mode }
            }) else { throw VaultError("固定字段与模板不匹配") }
        }
        for group in template.required {
            if !fields.contains(where: { group.contains($0.role?.field.key ?? $0.id) && $0.value?.isEmpty == false }) {
                let names = template.fields.filter { group.contains($0.key) }.map { $0.label[0] }
                throw VaultError("请填写\(names.joined(separator: "或"))")
            }
        }
    }
}

extension RelayRemoteRecord {
    func open(vault: String, key: Data) throws -> VaultRecord {
        let raw = try ProtoOriginCrypto.unsealWith(key32: key, vaultId: vault, context: "record/\(id)", bodyBase64: body)
        let record = try JSONDecoder().decode(VaultRecord.self, from: raw)
        guard UUID(uuidString: id) != nil, record.id == id else { throw VaultError("记录标识不匹配") }
        switch record {
        case .item(let item): try item.validate(editing: false)
        case .category(let category):
            guard !category.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw VaultError("分类名称为空") }
        case .deleted: break
        }
        return record
    }
}

struct PendingChange: Codable, Equatable {
    let op: String
    let id: String
    let base: Int
    let body: String
}

struct SyncJournal: Codable {
    var versions: [String: Int] = [:]
    var dirty: Set<String> = []
    var tombstones: Set<String> = []
    var inflight: PendingChange?
    var conflicts: [String: VaultRecord] = [:]
}

extension VaultPayload {
    func record(_ id: String) throws -> VaultRecord {
        if let item = entries.first(where: { $0.id == id }) { return .item(item) }
        if let category = categories.first(where: { $0.id == id }) { return .category(category) }
        if journal.tombstones.contains(id) { return .deleted(id) }
        throw VaultError("本地待同步记录不存在")
    }

    mutating func prepareUpload(vault: String, key: Data) throws -> PendingChange? {
        if let inflight = journal.inflight { return inflight }
        guard let id = journal.dirty.first(where: { journal.conflicts[$0] == nil }) else { return nil }
        let body = try record(id).seal(vault: vault, key: key)
        let change = PendingChange(op: UUID().uuidString.lowercased(), id: id, base: journal.versions[id] ?? 0, body: body)
        // 发出前先保存固定请求。等待回执期间再次修改会重新入队，回执只清理在途请求。
        journal.inflight = change
        journal.dirty.remove(id)
        return change
    }

    mutating func apply(_ record: VaultRecord) {
        switch record {
        case .category(let category):
            if let i = categories.firstIndex(where: { $0.id == category.id }) {
                categories[i] = category
            } else {
                categories.append(category)
            }
        case .item(let item):
            if let i = entries.firstIndex(where: { $0.id == item.id }) {
                entries[i] = item
            } else {
                entries.insert(item, at: 0)
            }
            modified[item.id] = Date()
        case .deleted(let id):
            entries.removeAll { $0.id == id }
            modified.removeValue(forKey: id)
            journal.tombstones.insert(id)
            journal.conflicts.removeValue(forKey: id)
            journal.dirty.remove(id)
        }
    }

    mutating func receive(_ remote: RelayRemoteRecord, vault: String, key: Data) throws {
        guard remote.version > 0 else { throw VaultError("中继记录版本无效") }
        let id = remote.id
        let incoming = try remote.open(vault: vault, key: key)
        let localVersion = journal.versions[id] ?? 0
        // 永久删除在桌面协议中不可逆，回放旧删除时也要阻止后续普通修改复活条目。
        if case .deleted = incoming {
            apply(incoming)
            journal.versions[id] = max(localVersion, remote.version)
            if localVersion > remote.version { journal.dirty.insert(id) }
            return
        }
        if remote.version <= localVersion { return }
        journal.versions[id] = remote.version
        if journal.tombstones.contains(id) {
            journal.dirty.insert(id)
        } else if journal.dirty.contains(id) {
            if try record(id) == incoming {
                journal.dirty.remove(id)
                journal.conflicts.removeValue(forKey: id)
            } else {
                journal.conflicts[id] = incoming
            }
        } else {
            apply(incoming)
        }
    }

    mutating func purge(_ ids: Set<String>) {
        entries.removeAll { ids.contains($0.id) }
        for id in ids {
            modified.removeValue(forKey: id)
            journal.conflicts.removeValue(forKey: id)
            if journal.versions[id] != nil || journal.inflight?.id == id {
                journal.tombstones.insert(id)
                journal.dirty.insert(id)
            } else {
                journal.dirty.remove(id)
            }
        }
    }
}
