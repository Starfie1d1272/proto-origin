package com.protoorigin.android

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Base64
import java.util.UUID
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

val json = Json { ignoreUnknownKeys = true; encodeDefaults = true; explicitNulls = false }
fun uuid() = UUID.randomUUID().toString()
fun now() = Instant.now().epochSecond
fun dateText(seconds: Long): String = Instant.ofEpochSecond(seconds).atZone(ZoneId.systemDefault())
    .format(DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm"))
fun b64(data: ByteArray): String = Base64.getEncoder().encodeToString(data)
fun unb64(data: String): ByteArray = Base64.getDecoder().decode(data)
fun validId(id: String): Boolean = id.length == 36 && runCatching { UUID.fromString(id).toString() == id }.getOrDefault(false)

@Serializable
data class TemplateField(
    val key: String, val slot: String? = null, val label: List<String>, val mode: String,
    val placeholder: List<String>? = null, val lines: Int = 1, val mono: Boolean = false
)

@Serializable
data class Template(
    val id: String, val tag: String? = null, val label: List<String>, val group: String,
    val icon: String, val description: List<String>, val nameExample: List<String>,
    val keywords: String, val fields: List<TemplateField>, val required: List<List<String>>
) {
    fun draft() = Entry(kind = if (tag == null) id else "custom", fields = fields.map { f ->
        val fieldId = if (tag != null && f.slot != null) {
            val raw = uuid()
            raw.take(9) + tag + "-8" + f.slot + raw.drop(18)
        } else f.key
        Field(fieldId, f.label.first(), f.mode, if (tag == null) null else "")
    })
}

object Templates {
    lateinit var all: List<Template>
        private set

    fun load(text: String) {
        all = json.decodeFromString<List<Template>>(text)
    }

    fun get(id: String) = all.firstOrNull { it.id == id } ?: error("无法识别该条目模板")
}

@Serializable
data class Field(val id: String, val label: String, val mode: String, val value: String? = null) {
    // 跨端通过 UUID v8 的 tag 和 slot 识别角色，用户可修改字段名。
    val family: Template? get() {
        if (id.length != 36 || id[14] != '8' || id[19] !in "89ab" || !validId(id)) return null
        return Templates.all.firstOrNull { t ->
            t.tag == id.substring(9, 13) && t.fields.any { it.slot == id.substring(15, 18) }
        }
    }
    val role: TemplateField? get() = family?.fields?.first { it.slot == id.substring(15, 18) }
    val secret: Boolean get() = mode == "secret" || role?.mode == "secret"
}

@Serializable
data class Entry(
    val id: String = uuid(), val kind: String, val name: String = "", val alias: String? = null,
    val notes: String? = null, val category: String? = null, val expires: Long? = null,
    val trashed: Boolean = false, val trashed_at: Long? = null, val fields: List<Field>
) {
    val templateId: String get() = if (kind == "custom")
        fields.mapNotNull { it.family?.id }.distinct().singleOrNull() ?: "custom" else kind
    val totpSecret: String? get() = if (templateId == "totp") fields.firstOrNull { it.role?.key == "seed" }?.value else null

    fun loginClipboardText(lang: String): String? {
        if (kind != "login" || trashed) return null
        val username = fields.firstOrNull { it.id == "username" }?.value
        val password = fields.firstOrNull { it.id == "password" }?.value
        if (username.isNullOrEmpty() || password.isNullOrEmpty()) return null
        return if (lang == "en") "Username: $username\nPassword: $password" else "账号：$username\n密码：$password"
    }

    fun validate(editing: Boolean = false) {
        require(name.isNotBlank()) { "请输入条目名称" }
        require(validId(id) && (category == null || validId(category)) &&
            fields.map { it.id }.distinct().size == fields.size) { "分类、条目或字段标识无效" }
        val tpl = Templates.get(templateId)
        if (kind == "custom") {
            require(fields.isNotEmpty() && fields.all {
                validId(it.id) && it.label.isNotBlank() && it.mode in setOf("text","secret","multiline") && it.value != null
            }) { "请添加字段并填写字段名称" }
            if (!editing) return
        } else {
            require(tpl.tag == null && fields.size == tpl.fields.size && fields.all { f ->
                tpl.fields.any { it.key == f.id && it.mode == f.mode }
            }) { "固定字段与模板不匹配" }
        }
        for (group in tpl.required) {
            require(fields.any { (it.role?.key ?: it.id) in group && !it.value.isNullOrEmpty() }) {
                "请填写" + tpl.fields.filter { it.key in group }.joinToString("或") { it.label.first() }
            }
        }
    }
}

@Serializable data class Category(val id: String = uuid(), val name: String, val deleted: Boolean = false)
@Serializable data class LogEntry(val action: String, val time: Long = now())
data class Keys(val key: ByteArray, val salt: ByteArray)

@Serializable
data class Vault(
    val name: String = "主保险库", val entries: List<Entry> = emptyList(),
    val categories: List<Category> = emptyList(), val unassigned: String = "未分类",
    val modified: Map<String,Long> = emptyMap(), val journal: Journal = Journal(),
    val backupId: String = uuid(), val recovery: String = b64(Crypto.random(32)),
    val logs: List<LogEntry> = emptyList(), val idle: Int = 5, val clip: Int = 30, val retention: Int = 30,
    val push: Boolean = true, val approvals: Boolean = true, val endpoint: String = "", val pin: String? = null,
    val session: Session? = null, val pairing: Pairing? = null, val devices: List<Device> = emptyList()
) {
    fun logged(action: String?) = if (action == null) this else copy(logs = listOf(LogEntry(action)) + logs.take(199))
    fun categoryName(id: String?) = categories.firstOrNull { it.id == id && !it.deleted }?.name ?: unassigned
    val visibleCategories get() = listOf(Category("uncategorized", unassigned)) + categories.filterNot { it.deleted }

    fun saveCategory(id: String?, name: String): Vault {
        val text = name.trim()
        require(text.codePointCount(0, text.length) <= 100 && (text.isNotBlank() || id == "uncategorized")) {
            "分类名称需为 1 到 100 个字符"
        }
        if (id == "uncategorized") return copy(unassigned = text.ifEmpty { "未分类" })
        val category = Category(id ?: uuid(), text)
        require(id == null || categories.any { it.id == id && !it.deleted }) { "分类已删除" }
        val next = if (id == null) categories + category else categories.map { if (it.id == id) category else it }
        return copy(categories = next, journal = journal.copy(dirty = journal.dirty + category.id))
    }

    fun deleteCategory(id: String): Vault {
        require(categories.any { it.id == id && !it.deleted }) { "该分类不能删除" }
        val dirty = journal.dirty.toMutableSet()
        dirty.add(id)
        val next = entries.map {
            if (it.category != id) it else {
                dirty.add(it.id)
                it.copy(category = null)
            }
        }
        return copy(entries = next, categories = categories.map { if (it.id == id) it.copy(deleted = true) else it },
            journal = journal.copy(dirty = dirty))
    }

    fun filteredEntries(query: String, folder: String?, group: String?, lang: String): List<Entry> {
        val q = query.trim()
        return entries.filter { e ->
            val tpl = Templates.get(e.templateId)
            val categoryId = categories.firstOrNull { it.id == e.category && !it.deleted }?.id ?: "uncategorized"
            !e.trashed && (folder == null || folder == categoryId) && (group == null || group == tpl.group) &&
                (q.isEmpty() || listOfNotNull(e.name, e.alias, e.notes, categoryName(e.category), tpl.keywords,
                    tpl.label[if (lang == "en") 1 else 0]).any { it.contains(q, true) } ||
                    e.fields.any { !it.secret && it.value?.contains(q, true) == true })
        }
    }
}
fun freshKeys(password: String): Keys {
    require(password.codePointCount(0, password.length) >= 4) { "主密码至少需要 4 个字符" }
    val salt = Crypto.random(16)
    val raw = password.encodeToByteArray()
    return try { Keys(Crypto.derive(raw, salt), salt) } finally { raw.fill(0) }
}
