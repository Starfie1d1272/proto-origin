package com.protoorigin.android

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*

@Serializable
data class Record(val type: String, val data: JsonObject) {
    val id: String get() = data.getValue("id").jsonPrimitive.content
    fun item() = json.decodeFromJsonElement<Entry>(data)
    fun category() = json.decodeFromJsonElement<Category>(data)

    fun seal(vault: String, key: ByteArray): String {
        val raw = json.encodeToString(this).encodeToByteArray()
        return try { Crypto.seal(key, vault, "record/$id", raw) } finally { raw.fill(0) }
    }

    companion object {
        fun item(e: Entry) = Record("item", json.encodeToJsonElement(e).jsonObject)
        fun category(c: Category) = Record("category", json.encodeToJsonElement(c).jsonObject)
        fun deleted(id: String) = Record("deleted", buildJsonObject { put("id", id) })
    }
}

@Serializable
data class RemoteRecord(val id: String, val version: Long, val body: String, val source: String = "") {
    fun open(vault: String, key: ByteArray): Record {
        val raw = Crypto.open(key, vault, "record/$id", body)
        val record = try { json.decodeFromString<Record>(raw.decodeToString()) } finally { raw.fill(0) }
        require(validId(id) && record.id == id) { "记录标识不匹配" }
        // 对比本地记录前统一解码可选字段，避免远端省略空字段引入虚假冲突。
        return when (record.type) {
            "item" -> Record.item(record.item().also { it.validate() })
            "category" -> Record.category(record.category().also { require(it.name.isNotBlank()) { "分类名称为空" } })
            "deleted" -> Record.deleted(id)
            else -> error("未知记录类型")
        }
    }
}

@Serializable data class Change(val op: String, val id: String, val base: Long, val body: String)
@Serializable
data class Journal(
    val versions: Map<String, Long> = emptyMap(), val dirty: Set<String> = emptySet(),
    val tombstones: Set<String> = emptySet(), val inflight: Change? = null,
    val conflicts: Map<String, Record> = emptyMap()
)

fun Vault.record(id: String): Record {
    entries.find { it.id == id }?.let { return Record.item(it) }
    categories.find { it.id == id }?.let { return Record.category(it) }
    require(id in journal.tombstones) { "待同步记录不存在" }
    return Record.deleted(id)
}

fun Vault.prepareUpload(vault: String, key: ByteArray): Vault {
    if (journal.inflight != null) return this
    val id = journal.dirty.firstOrNull { it !in journal.conflicts } ?: return this
    val change = Change(uuid(), id, journal.versions[id] ?: 0L, record(id).seal(vault, key))
    // 请求发送前持久化 op 和完整密文。等待回执时的再次编辑独立进入 dirty。
    return copy(journal = journal.copy(inflight = change, dirty = journal.dirty - id))
}

fun Vault.applyRecord(record: Record): Vault {
    val id = record.id
    return when (record.type) {
        "item" -> {
            val entry = record.item()
            val next = if (entries.any { it.id == id }) entries.map { if (it.id == id) entry else it }
                else listOf(entry) + entries
            copy(entries = next, modified = modified + (id to now()))
        }
        "category" -> {
            val category = record.category()
            copy(categories = if (categories.any { it.id == id }) categories.map { if (it.id == id) category else it }
                else categories + category)
        }
        "deleted" -> copy(entries = entries.filterNot { it.id == id }, modified = modified - id,
            journal = journal.copy(tombstones = journal.tombstones + id, conflicts = journal.conflicts - id,
                dirty = journal.dirty - id))
        else -> error("未知记录类型")
    }
}

fun Vault.receive(remote: RemoteRecord, vault: String, key: ByteArray): Vault {
    require(remote.version > 0) { "无效记录版本" }
    val incoming = remote.open(vault, key)
    val id = incoming.id
    val local = journal.versions[id] ?: 0L
    // 删除记录优先，遇到旧客户端再次上传的普通版本也必须保留永久删除。
    if (incoming.type == "deleted") {
        val next = applyRecord(incoming)
        return next.copy(journal = next.journal.copy(
            versions = journal.versions + (id to maxOf(local, remote.version)),
            dirty = if (local > remote.version) next.journal.dirty + id else next.journal.dirty))
    }
    if (local >= remote.version) return this
    val next = journal.copy(versions = journal.versions + (id to remote.version))
    return when {
        id in journal.tombstones -> copy(journal = next.copy(dirty = next.dirty + id))
        id !in journal.dirty -> copy(journal = next).applyRecord(incoming)
        record(id) == incoming -> copy(journal = next.copy(dirty = next.dirty - id, conflicts = next.conflicts - id))
        else -> copy(journal = next.copy(conflicts = next.conflicts + (id to incoming)))
    }
}

fun Vault.purge(ids: Set<String>): Vault {
    if (ids.isEmpty()) return this
    val sent = ids.filter { it in journal.versions || it == journal.inflight?.id }
    return copy(entries = entries.filterNot { it.id in ids }, modified = modified - ids,
        journal = journal.copy(conflicts = journal.conflicts - ids, tombstones = journal.tombstones + sent,
            dirty = journal.dirty - ids + sent))
}

fun Vault.purgeExpired(): Vault {
    val cutoff = now() - retention * 86400L
    val expired = entries.filter { it.trashed && it.trashed_at != null && it.trashed_at <= cutoff }.map { it.id }.toSet()
    return if (expired.isEmpty()) this else purge(expired).logged("AUTO_PURGE_TRASH")
}
