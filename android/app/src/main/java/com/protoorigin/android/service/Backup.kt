package com.protoorigin.android

import kotlinx.serialization.Serializable
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import java.time.Instant

/** 与桌面和 iOS 保持相同的备份封装，恢复结果始终是独立、未配对的新库。 */
object Backup {
    @Serializable
    private data class PasswordWrap(
        val format: Int,
        val memory_kib: Int,
        val iterations: Int,
        val lanes: Int,
        val salt: String,
        val body: String,
    )

    @Serializable
    private data class RecoveryWrap(val format: Int, val body: String)

    @Serializable
    private data class Envelope(
        val format: Int,
        val id: String,
        val backup_id: String,
        val password_wrap: PasswordWrap,
        val recovery_wrap: RecoveryWrap,
        val body: String,
    )

    @Serializable
    private data class Snapshot(
        val id: String,
        val backup_id: String,
        val exported_at: Long,
        val password_wrap: PasswordWrap,
        val recovery_wrap: RecoveryWrap,
        val records: List<RemoteRecord>,
    )

    @Serializable
    private data class RecoveryFile(
        val format: Int,
        val kind: String,
        val vault_id: String,
        val recovery: String,
    )

    fun credential(vault: Vault): ByteArray = json.encodeToString(
        RecoveryFile(1, "protoorigin-recovery", vault.backupId, vault.recovery),
    ).toByteArray(Charsets.UTF_8)

    fun export(vault: Vault, keys: Keys): ByteArray {
        val id = vault.backupId
        require(validId(id)) { "保险库备份标识无效" }
        require(keys.key.size == 32 && keys.salt.size == 16) { "本机保险库密钥无效" }
        val key = Crypto.random(32)
        val recoveryKey = unb64(vault.recovery)
        try {
            require(recoveryKey.size == 32) { "恢复密钥长度无效" }
            val backupId = uuid()
            val password = PasswordWrap(
                1, 65536, 3, 4, b64(keys.salt),
                Crypto.seal(keys.key, id, "wrap/password", key),
            )
            val recovery = RecoveryWrap(1, Crypto.seal(recoveryKey, id, "wrap/recovery", key))
            val records = vault.categories.map { Record.category(it) } + vault.entries.map { Record.item(it) } +
                vault.journal.tombstones.map { Record.deleted(it) }
            require(records.map { it.id }.toSet().size == records.size) { "备份中存在重复记录标识" }
            val sealedRecords = records.map { record ->
                require(validId(record.id)) { "备份记录标识无效" }
                if (record.type == "item") record.item().validate(editing = false)
                val version = vault.journal.versions[record.id] ?: 0L
                require(version >= 0) { "备份记录版本无效" }
                RemoteRecord(record.id, version, record.seal(id, key), "")
            }
            val snapshot = Snapshot(id, backupId, now(), password, recovery, sealedRecords)
            val clear = json.encodeToString(snapshot).toByteArray(Charsets.UTF_8)
            val body = try { Crypto.seal(key, id, "backup/$backupId", clear) } finally { clear.fill(0) }
            return json.encodeToString(Envelope(1, id, backupId, password, recovery, body))
                .toByteArray(Charsets.UTF_8)
        } finally {
            key.fill(0)
            recoveryKey.fill(0)
        }
    }

    fun restore(bytes: ByteArray, password: String, recovery: ByteArray? = null): Pair<Vault, Keys> {
        val root = json.parseToJsonElement(bytes.toString(Charsets.UTF_8)).jsonObject
        if (root["version"] != null && root["version"] != JsonNull) {
            return restoreLegacy(root, password, recovery)
        }
        val envelope = json.decodeFromJsonElement<Envelope>(root)
        val wrap = envelope.password_wrap
        require(envelope.format == 1 && validId(envelope.id) && validId(envelope.backup_id) &&
            envelope.recovery_wrap.format == 1 && wrap.format == 1 && wrap.memory_kib == 65536 &&
            wrap.iterations == 3 && wrap.lanes == 4) { "不支持的备份或密码封装格式" }
        val salt = unb64(wrap.salt)
        require(salt.size == 16) { "备份密码盐长度无效" }
        val keys: Keys
        val key: ByteArray
        if (recovery == null) {
            val input = password.toByteArray(Charsets.UTF_8)
            val derived = try { Crypto.derive(input, salt) } finally { input.fill(0) }
            try {
                key = Crypto.open(derived, envelope.id, "wrap/password", wrap.body)
                require(key.size == 32) { "备份密钥长度无效" }
            } catch (error: Exception) {
                derived.fill(0)
                throw error
            }
            keys = Keys(derived, salt)
        } else {
            val file = json.decodeFromString<RecoveryFile>(recovery.toString(Charsets.UTF_8))
            require(file.format == 1 && file.kind == "protoorigin-recovery" && file.vault_id == envelope.id) {
                "恢复凭据无效或与备份不匹配"
            }
            val credential = unb64(file.recovery)
            key = try {
                require(credential.size == 32) { "恢复密钥长度无效" }
                Crypto.open(credential, envelope.id, "wrap/recovery", envelope.recovery_wrap.body)
            } finally { credential.fill(0) }
            require(key.size == 32) { "备份密钥长度无效" }
            keys = try { freshKeys(password) } catch (error: Exception) {
                key.fill(0)
                throw error
            }
        }
        try {
            val clear = Crypto.open(key, envelope.id, "backup/${envelope.backup_id}", envelope.body)
            val snapshot = try {
                json.decodeFromString<Snapshot>(clear.toString(Charsets.UTF_8))
            } finally { clear.fill(0) }
            // 两份封装都经过快照认证，不能只核对当前恢复方式所使用的那一份。
            require(snapshot.id == envelope.id && snapshot.backup_id == envelope.backup_id &&
                snapshot.password_wrap == wrap && snapshot.recovery_wrap == envelope.recovery_wrap) {
                "备份标识或密钥封装完整性校验失败"
            }
            val ids = mutableSetOf<String>()
            var vault = Vault(name = "恢复的保险库")
            for (remote in snapshot.records) {
                require(remote.version >= 0 && validId(remote.id) && ids.add(remote.id)) { "备份记录清单无效" }
                vault = vault.applyRecord(remote.open(envelope.id, key))
            }
            return vault to keys
        } catch (error: Exception) {
            keys.key.fill(0)
            throw error
        } finally { key.fill(0) }
    }

    private fun restoreLegacy(root: JsonObject, password: String, recovery: ByteArray?): Pair<Vault, Keys> {
        val version = root.getValue("version").jsonPrimitive.int
        require(version == 1 || version == 2) { "不支持的本地保险库版本" }
        val salt = unb64(root.getValue("saltBase64").jsonPrimitive.content)
        require(salt.size == 16) { "本地保险库密码盐长度无效" }
        val effectivePassword = if (version == 1 && recovery == null) password.trim() else password
        val oldKey = if (recovery != null) {
            val lines = recovery.toString(Charsets.UTF_8).lineSequence().filter { it.isNotEmpty() }.toList()
            require(version == 1 && lines.firstOrNull() == "PROTOORIGIN-RECOVERY-V1") { "恢复凭据无效" }
            val hex = lines.firstOrNull { it.startsWith("key=") }?.removePrefix("key=")
            require(hex != null && hex.length == 64 && hex.all { it in "0123456789abcdefABCDEF" }) { "恢复凭据无效" }
            hex.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        } else {
            val input = effectivePassword.toByteArray(Charsets.UTF_8)
            try {
                if (version == 1) Crypto.legacyKey(input, salt) else Crypto.derive(input, salt)
            } finally { input.fill(0) }
        }
        var outputKeys: Keys? = null
        try {
            val sealed = unb64(root.getValue("sealedPayloadBase64").jsonPrimitive.content)
            val clear = Crypto.legacyOpen(oldKey, sealed)
            val payload = try { json.parseToJsonElement(clear.toString(Charsets.UTF_8)).jsonObject }
                finally { clear.fill(0) }
            val restored = if (version == 1) migrateV1(payload) else restoreV2(payload)
            outputKeys = if (version == 2 && recovery == null) Keys(oldKey.copyOf(), salt) else freshKeys(effectivePassword)
            return restored to outputKeys
        } catch (error: Exception) {
            outputKeys?.key?.fill(0)
            throw error
        } finally { oldKey.fill(0) }
    }

    private fun restoreV2(payload: JsonObject): Vault {
        val entries = json.decodeFromJsonElement<List<Entry>>(payload.getValue("entries"))
        val categories = payload["categories"]?.let { json.decodeFromJsonElement<List<Category>>(it) } ?: emptyList()
        require((entries.map { it.id } + categories.map { it.id }).toSet().size == entries.size + categories.size) {
            "旧版保险库中存在重复记录标识"
        }
        entries.forEach { require(validId(it.id)) { "条目标识无效" }; it.validate(editing = false) }
        categories.forEach { require(validId(it.id) && it.name.isNotBlank()) { "分类无效" } }
        val modified = payload["modified"]?.jsonObject?.mapValues { (_, value) ->
            Instant.parse(value.jsonPrimitive.content).epochSecond
        } ?: emptyMap()
        return Vault(name = payload.getValue("vaultName").jsonPrimitive.content, entries = entries,
            categories = categories, modified = modified,
            unassigned = payload["unassignedName"]?.jsonPrimitive?.content ?: "未分类")
    }

    private fun migrateV1(payload: JsonObject): Vault {
        val mapped = payload["categoryIdToName"]?.takeUnless { it == JsonNull }?.jsonObject
            ?.mapValues { it.value.jsonPrimitive.content } ?: emptyMap()
        val categories = mapped.map { (id, name) ->
            require(validId(id) && name.isNotBlank()) { "旧版分类标识无效" }
            Category(id, name)
        }.toMutableList()
        for (element in payload.getValue("folders").jsonArray) {
            val name = element.jsonPrimitive.content
            if (name != "未分类" && name !in mapped.values && name !in mapped.keys) {
                require(name.isNotBlank()) { "旧版分类名称为空" }
                categories.add(Category(name = name))
            }
        }
        val entries = mutableListOf<Entry>()
        val modified = mutableMapOf<String, Long>()
        for (element in payload.getValue("entries").jsonArray) {
            val old = element.jsonObject
            val template = Templates.get(old.getValue("templateId").jsonPrimitive.content)
            val originalFields = old.getValue("fields").jsonObject
            val fieldMap = old["fieldIdMap"]?.takeUnless { it == JsonNull }?.jsonObject
            val draft = template.draft()
            val fields = draft.fields.mapIndexed { index, field ->
                val definition = template.fields[index]
                val mappedId = fieldMap?.get(definition.key)?.jsonPrimitive?.content
                field.copy(
                    id = if (template.tag != null && mappedId != null && validId(mappedId)) mappedId else field.id,
                    value = originalFields[definition.key]?.jsonPrimitive?.content ?: field.value,
                )
            }.toMutableList()
            for ((key, value) in originalFields) {
                if (template.fields.none { it.key == key }) {
                    val mappedId = fieldMap?.get(key)?.jsonPrimitive?.content ?: key
                    fields.add(Field(if (validId(mappedId)) mappedId else uuid(), key, "secret", value.jsonPrimitive.content))
                }
            }
            val id = old.getValue("id").jsonPrimitive.content.lowercase()
            require(validId(id)) { "旧版条目标识无效" }
            val deleted = old["deletedAt"]?.takeUnless { it == JsonNull }?.jsonPrimitive?.content?.let(Instant::parse)
            val category = old["categoryId"]?.takeUnless { it == JsonNull }?.jsonPrimitive?.content ?: categories
                .firstOrNull { it.name == old.getValue("folder").jsonPrimitive.content }?.id
            val entry = draft.copy(id = id, name = old.getValue("title").jsonPrimitive.content,
                notes = old.getValue("notes").jsonPrimitive.content, category = category, fields = fields,
                trashed = deleted != null, trashed_at = deleted?.epochSecond)
            entry.validate(editing = false)
            entries.add(entry)
            modified[id] = Instant.parse(old.getValue("updatedAt").jsonPrimitive.content).epochSecond
        }
        require((entries.map { it.id } + categories.map { it.id }).toSet().size == entries.size + categories.size) {
            "旧版保险库中存在重复记录标识"
        }
        return Vault(name = payload.getValue("vaultName").jsonPrimitive.content, entries = entries,
            categories = categories, modified = modified)
    }
}
