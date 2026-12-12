package com.protoorigin.android

import android.app.Application
import android.content.ClipData
import android.os.Build
import android.content.ClipDescription
import androidx.core.content.edit
import android.content.ClipboardManager
import android.net.Uri
import android.os.PersistableBundle
import android.os.SystemClock
import androidx.compose.runtime.*
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import java.io.File
import java.security.MessageDigest
import javax.crypto.Cipher
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.SerializationException

class VaultViewModel(app: Application) : AndroidViewModel(app) {
    private val store = VaultStore(File(app.noBackupFilesDir, "vaults"))
    private val prefs = app.getSharedPreferences("display", 0)
    private val clipboard = app.getSystemService(ClipboardManager::class.java)
    private var keys: Keys? = null
    private var wrapped by mutableStateOf<Wrapped?>(null)
    private var interaction = SystemClock.elapsedRealtime()
    private var autoAttempted = false
    private var clipMarker: String? = null
    private var clipDeadline = 0L
    private var noticeJob: Job? = null
    val sync = VaultSync(this, viewModelScope)
    private val seconds = MutableStateFlow(now())
    val clock = seconds.asStateFlow()

    var theme by mutableStateOf(prefs.getString("theme", "dark")!!)
    var lang by mutableStateOf(prefs.getString("lang", "zh")!!)
    var ids by mutableStateOf(emptyList<String>())
        private set
    var selected by mutableStateOf<String?>(null)
        private set
    var vault by mutableStateOf(Vault())
        private set
    var unlocked by mutableStateOf(false)
        private set
    var generation by mutableLongStateOf(0L)
        private set
    var busy by mutableStateOf(false)
        private set
    var tab by mutableIntStateOf(0)
    var folder by mutableStateOf<String?>(null)
    var group by mutableStateOf<String?>(null)
    var query by mutableStateOf("")
    var message by mutableStateOf<String?>(null)
        private set
    var copied by mutableStateOf<String?>(null)
        private set
    var remaining by mutableIntStateOf(0)
        private set
    val biometric get() = wrapped != null
    val linked get() = vault.devices.firstOrNull {
        it.id != vault.session?.deviceId && it.fingerprint == vault.session?.approverFingerprint
    }

    init {
        Templates.load(app.assets.open("templates.json").bufferedReader().use { it.readText() })
        try {
            ids = store.ids()
            select(prefs.getString("vault", null)?.takeIf { it in ids } ?: ids.firstOrNull())
        } catch (e: Exception) { failure(e) }
    }

    fun notifyUser(message: String) {
        this.message = message
        noticeJob?.cancel()
        noticeJob = viewModelScope.launch { delay(3500); this@VaultViewModel.message = null }
    }

    fun failure(error: Exception) {
        if (error is CancellationException) throw error
        notifyUser(when (error) {
            is SerializationException, is NoSuchElementException -> "数据格式无效，请检查文件或中继版本"
            is IllegalStateException, is IllegalArgumentException -> error.message ?: "操作失败"
            is java.io.IOException -> "读写失败，请检查文件权限、存储空间或连接"
            is java.security.GeneralSecurityException -> "生物凭据不可用，请使用主密码并重新启用"
            else -> "操作失败（" + error.javaClass.simpleName + "）"
        })
    }

    fun select(id: String?) {
        if (unlocked) lock()
        generation++
        selected = id
        busy = false
        autoAttempted = false
        wrapped = null
        message = null
        if (id != null) {
            try { wrapped = store.read(id).wrapped } catch (e: Exception) { failure(e) }
        }
    }

    fun activity() { interaction = SystemClock.elapsedRealtime() }

    fun tick() {
        seconds.value = now()
        if (unlocked && vault.idle > 0 && SystemClock.elapsedRealtime() - interaction >= vault.idle * 60_000L) lock()
        sync.expire()
        if (clipMarker != null) {
            remaining = ((clipDeadline - SystemClock.elapsedRealtime() + 999L) / 1000L).coerceAtLeast(0).toInt()
            if (remaining == 0) {
                copied = null
                clearExpiredClip()
            }
        }
    }

    fun clearExpiredClip() {
        val marker = clipMarker ?: return
        if (SystemClock.elapsedRealtime() < clipDeadline) return
        // 失焦时系统不允许读取剪贴板，回到前台再核对，不能删掉用户随后复制的内容。
        val description = clipboard.primaryClipDescription ?: return
        if (description.extras?.getString("com.protoorigin.clip") == marker) clipboard.clearPrimaryClip()
        clipMarker = null
    }

    fun copy(value: String, label: String) {
        if (!unlocked) return
        val marker = uuid()
        val clip = ClipData.newPlainText("ProtoOrigin", value)
        clip.description.extras = PersistableBundle().apply {
            val sensitive = if (Build.VERSION.SDK_INT >= 33) ClipDescription.EXTRA_IS_SENSITIVE else "android.content.extra.IS_SENSITIVE"
            putBoolean(sensitive, true)
            putString("com.protoorigin.clip", marker)
        }
        clipboard.setPrimaryClip(clip)
        clipMarker = marker
        clipDeadline = SystemClock.elapsedRealtime() + vault.clip * 1000
        copied = label
        remaining = vault.clip
        notifyUser("已复制 · ${vault.clip} 秒后清理")
    }

    fun background() { autoAttempted = false }

    fun resume(activity: FragmentActivity) {
        tick()
        if (!unlocked && !autoAttempted && biometric && !busy) unlockBiometric(activity)
    }

    // 所有耗时派生和文件导入均绑定发起时的库。切库或锁定后丢弃迟到的解锁结果。
    private fun openAsync(id: String, action: String, done: () -> Unit = {}, load: () -> Pair<Vault, Keys>) {
        if (busy) return
        val stamp = generation
        busy = true
        viewModelScope.launch {
            var candidate: Keys? = null
            try {
                val (payload, next) = withContext(Dispatchers.IO) { load() }
                candidate = next
                if (stamp != generation) return@launch
                val content = payload.purgeExpired().logged(action)
                val bio = if (id == selected) wrapped else null
                store.save(id, content, next, bio)
                if (unlocked) lock()
                generation++
                keys = next
                candidate = null
                vault = content
                wrapped = bio
                selected = id
                if (id !in ids) ids = ids + id
                prefs.edit { putString("vault", id) }
                unlocked = true
                busy = false
                activity()
                done()
            } catch (e: Exception) {
                if (stamp == generation) failure(e)
            } finally {
                candidate?.key?.fill(0)
                if (stamp == generation) busy = false
            }
        }
    }

    fun create(name: String, password: String, join: Boolean) {
        openAsync(uuid(), "CREATE_VAULT", { if (join) tab = 2 }) {
            Vault(name = name.trim().ifEmpty { "主保险库" }) to freshKeys(password)
        }
    }

    fun unlock(password: String) {
        val id = selected ?: return
        openAsync(id, "UNLOCK_PASSWORD") {
            val envelope = store.read(id)
            val salt = unb64(envelope.salt)
            val input = password.encodeToByteArray()
            val key = try { Crypto.derive(input, salt) } finally { input.fill(0) }
            try { envelope.decrypt(id, key) to Keys(key, salt) } catch (e: Exception) {
                key.fill(0)
                error("主密码错误或密文完整性校验失败")
            }
        }
    }

    fun authenticate(activity: FragmentActivity, title: String, cipher: () -> Cipher? = { null }, success: (Cipher?) -> Unit) {
        if (busy) return
        val stamp = generation
        busy = true
        try {
            Biometrics.prompt(activity, title, cipher()) { result ->
                if (stamp == generation) {
                    busy = false
                    try { success(result.getOrThrow()) } catch (e: Exception) { failure(e) }
                }
            }
        } catch (e: Exception) {
            busy = false
            failure(e)
        }
    }

    fun unlockBiometric(activity: FragmentActivity) {
        val id = selected ?: return
        val data = wrapped ?: return
        autoAttempted = true
        authenticate(activity, "解锁 ProtoOrigin 本地保险库", { Biometrics.cipher(id, data) }) { cipher ->
            openAsync(id, "UNLOCK_BIOMETRIC") {
                val envelope = store.read(id)
                val key = checkNotNull(cipher).doFinal(unb64(data.body))
                try { envelope.decrypt(id, key) to Keys(key, unb64(envelope.salt)) }
                catch (e: Exception) { key.fill(0); throw e }
            }
        }
    }

    fun toggleBiometric(activity: FragmentActivity, enabled: Boolean) {
        val id = selected ?: return
        val current = keys ?: return
        if (enabled) {
            authenticate(activity, "开启生物识别自动解锁", { Biometrics.cipher(id) }) { cipher ->
                val authorized = checkNotNull(cipher)
                val next = Wrapped(b64(authorized.iv), b64(authorized.doFinal(current.key)))
                persist(vault.logged("ENABLE_BIOMETRIC"), current, next)
            }
        } else {
            try {
                persist(vault.logged("DISABLE_BIOMETRIC"), current, null)
                Biometrics.remove(id)
            } catch (e: Exception) { failure(e) }
        }
    }

    fun changePassword(current: String, password: String, done: () -> Unit) {
        val old = keys ?: return
        val id = selected ?: return
        if (busy) return
        val stamp = generation
        busy = true
        viewModelScope.launch {
            var rotated: Keys? = null
            try {
                val next = withContext(Dispatchers.Default) {
                    val bytes = current.encodeToByteArray()
                    val check = try { Crypto.derive(bytes, old.salt) } finally { bytes.fill(0) }
                    try { require(MessageDigest.isEqual(check, old.key)) { "原主密码错误" } } finally { check.fill(0) }
                    freshKeys(password)
                }
                rotated = next
                if (stamp != generation) return@launch
                val remove = biometric
                persist(vault.logged("CHANGE_PASSWORD"), next, null)
                old.key.fill(0)
                rotated = null
                done()
                if (remove) Biometrics.remove(id)
            } catch (e: Exception) {
                if (stamp == generation) failure(e)
            } finally {
                rotated?.key?.fill(0)
                if (stamp == generation) busy = false
            }
        }
    }

    private fun persist(next: Vault, using: Keys, bio: Wrapped?) {
        store.save(checkNotNull(selected), next, using, bio)
        keys = using
        wrapped = bio
        vault = next
    }

    fun save(next: Vault, action: String? = null) {
        persist(next.logged(action), checkNotNull(keys) { "保险库已锁定" }, wrapped)
    }

    fun update(action: String?, edit: (Vault) -> Vault): Boolean {
        if (!unlocked) return false
        return try {
            save(edit(vault), action)
            true
        } catch (e: Exception) {
            failure(e)
            false
        }
    }

    fun saveEntry(entry: Entry, original: Entry?): Boolean = update(if (original == null) "CREATE_ITEM" else "UPDATE_ITEM") { data ->
        entry.validate(true)
        require(entry.category == null || data.categories.any { it.id == entry.category && !it.deleted }) { "分类已删除，请重新选择" }
        require(data.entries.firstOrNull { it.id == entry.id } == original && entry.id !in data.journal.tombstones) {
            "编辑期间条目已变更，请重新打开核对"
        }
        data.applyRecord(Record.item(entry)).copy(journal = data.journal.copy(dirty = data.journal.dirty + entry.id))
    }

    fun trash(entry: Entry, trashed: Boolean) = update(if (trashed) "TRASH_ITEM" else "RESTORE_ITEM") { data ->
        check(data.entries.firstOrNull { it.id == entry.id } == entry) { "条目已变更，请重新打开核对" }
        val next = entry.copy(trashed = trashed, trashed_at = if (trashed) now() else null)
        data.applyRecord(Record.item(next)).copy(journal = data.journal.copy(dirty = data.journal.dirty + entry.id))
    }
    fun sendField(value: String) = sync.sendField(value)

    fun lock() {
        if (unlocked) update("LOCK_VAULT") { it }
        generation++
        keys?.key?.fill(0)
        keys = null
        sync.reset()
        vault = Vault()
        unlocked = false
        autoAttempted = true
        busy = false
        tab = 0
        query = ""
        group = null
        folder = null
        copied = null
        message = null
    }

    fun export(uri: Uri, recovery: Boolean) {
        val snapshot = vault
        val key = keys ?: return
        val stamp = generation
        if (busy) return
        busy = true
        viewModelScope.launch {
            try {
                val bytes = withContext(Dispatchers.Default) {
                    if (recovery) Backup.credential(snapshot) else Backup.export(snapshot, key)
                }
                try {
                    if (stamp != generation) return@launch
                    withContext(Dispatchers.IO) {
                        checkNotNull(getApplication<Application>().contentResolver.openOutputStream(uri, "wt")) {
                            "无法打开文件"
                        }.use { it.write(bytes) }
                    }
                } finally { bytes.fill(0) }
                if (stamp == generation) notifyUser("文件已导出，请分开保管快照和恢复凭据")
            } catch (e: Exception) { if (stamp == generation) failure(e) }
            finally { if (stamp == generation) busy = false }
        }
    }

    fun restore(uri: Uri, password: String, recovery: Uri?, done: () -> Unit, recoveryText: String? = null) {
        val resolver = getApplication<Application>().contentResolver
        openAsync(uuid(), "RESTORE_BACKUP", done) {
            val bytes = checkNotNull(resolver.openInputStream(uri)) { "无法打开快照" }.use { it.readBytes() }
            val file = if (recovery != null) checkNotNull(resolver.openInputStream(recovery)) {
                "无法打开恢复凭据"
            }.use { it.readBytes() } else recoveryText?.encodeToByteArray()
            try { Backup.restore(bytes, password, file) } finally { file?.fill(0) }
        }
    }

    override fun onCleared() {
        generation++
        keys?.key?.fill(0)
    }
}
