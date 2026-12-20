package com.protoorigin.android

import java.io.File
import kotlinx.serialization.encodeToString
import org.junit.Assert.*
import org.junit.BeforeClass
import org.junit.Test

class VaultTest {
    companion object {
        @BeforeClass @JvmStatic fun load() = Templates.load(File("../../ui/templates.json").readText())
    }

    private val key = Crypto.random(32)
    private val id = uuid()
    private val entry = Templates.get("token").draft().let { e ->
        e.copy(name = "服务端", fields = e.fields.map { it.copy(value = if (it.secret) "hiddenXYZ" else "visible") })
    }

    @Test fun demandApprovalBindsScopeAndTime() {
        val request = json.decodeFromString<DemandApproval>(
            """{"client":"Codex","tool":"forward_http","summary":"GET /issues","scopes":["exact","method"],"max_minutes":15,"cooldown":60}"""
        )
        val approved = request.decision(true, 5, "method", null)
        assertEquals("\"approval_decision\"", approved["kind"].toString())
        assertEquals("\"method\"", approved["scope"].toString())
        assertEquals("5", approved["minutes"].toString())
        val denied = request.decision(false, 0, "exact", 300)
        assertEquals("\"once\"", denied["scope"].toString())
        assertEquals("300", denied["cooldown"].toString())
        assertThrows(IllegalArgumentException::class.java) { request.decision(true, 16, "exact", null) }
        assertThrows(IllegalArgumentException::class.java) { request.decision(true, 5, "site", null) }
    }

    @Test fun loginClipboardPreservesValuesAndOmitsOtherFields() {
        val login = Entry(kind = "login", name = "Example", notes = "private", fields = listOf(
            Field("password", "密码", "secret", "  fixture! "),
            Field("website", "站点", "text", "https://example.test"),
            Field("username", "账号", "text", "示例@example.test")
        ))
        assertEquals("账号：示例@example.test\n密码：  fixture! ", login.loginClipboardText("zh"))
        assertEquals("Username: 示例@example.test\nPassword:   fixture! ", login.loginClipboardText("en"))
        assertNull(login.copy(trashed = true).loginClipboardText("zh"))
        assertNull(login.copy(fields = login.fields.drop(1)).loginClipboardText("zh"))
        assertNull(entry.loginClipboardText("zh"))
    }

    @Test fun inflightIsStableAcrossRestartsAndLaterEdits() {
        val original = Vault(entries = listOf(entry), journal = Journal(dirty = setOf(entry.id)))
        val sent = original.prepareUpload(id, key)
        val changed = sent.copy(entries = listOf(entry.copy(name = "later")),
            journal = sent.journal.copy(dirty = setOf(entry.id)))
        val replay = json.decodeFromString<Vault>(json.encodeToString(changed)).prepareUpload(id, key)
        assertEquals(sent.journal.inflight, replay.journal.inflight)
        assertTrue(entry.id in replay.journal.dirty)
        val next = replay.copy(journal = replay.journal.copy(inflight = null, versions = mapOf(entry.id to 1)))
            .prepareUpload(id, key)
        assertEquals(1L, next.journal.inflight!!.base)
        assertNotEquals(sent.journal.inflight!!.op, next.journal.inflight.op)
    }

    @Test fun conflictAndPermanentDeletionCannotResurrect() {
        val data = Vault(entries = listOf(entry), journal = Journal(dirty = setOf(entry.id)))
        val remote = Record.item(entry.copy(name = "远端"))
        val conflict = data.receive(RemoteRecord(entry.id, 2, remote.seal(id, key)), id, key)
        assertEquals(remote, conflict.journal.conflicts[entry.id])
        assertEquals(entry, conflict.entries.single())
        val removed = conflict.receive(RemoteRecord(entry.id, 3, Record.deleted(entry.id).seal(id, key)), id, key)
        val afterReplay = removed.receive(RemoteRecord(entry.id, 4, remote.seal(id, key)), id, key)
        assertTrue(afterReplay.entries.isEmpty() && afterReplay.journal.conflicts.isEmpty())
        assertEquals(4L, afterReplay.prepareUpload(id, key).journal.inflight!!.base)
    }

    @Test fun oldTrashWithUnknownTimestampIsKeptDuringActivation() {
        val valid = entry.copy(trashed = true)
        val expired = valid.copy(id = uuid(), trashed_at = now() - 33 * 86400)
        val data = Vault(entries = listOf(valid, expired), journal = Journal(versions = mapOf(expired.id to 1)))
        val purged = data.purgeExpired()
        assertEquals(listOf(valid), purged.entries)
        assertEquals(setOf(expired.id), purged.journal.tombstones)
        assertEquals(setOf(expired.id), purged.journal.dirty)
    }

    @Test fun deleteCategoryCoversTrashAndSearchExcludesSecrets() {
        val cat = Category(name = "A")
        val member = entry.copy(category = cat.id)
        val data = Vault(entries = listOf(member, member.copy(id = uuid(), trashed = true)), categories = listOf(cat))
        assertTrue(data.filteredEntries("hiddenXYZ", null, null, "zh").isEmpty())
        assertEquals(listOf(member), data.filteredEntries("visible", cat.id, null, "zh"))
        val updated = data.deleteCategory(cat.id)
        assertTrue(updated.entries.all { it.category == null })
        assertEquals(3, updated.journal.dirty.size)
    }

    @Test fun totpRfcVectorsAndInvalidInputs() {
        val seed = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
        assertEquals("287082" to 1, totp(seed, 59))
        assertEquals("94287082" to 1, totp("otpauth://totp/a?secret=$seed&digits=8", 59))
        assertEquals("46119246" to 1, totp("otpauth://totp/test?secret=${seed}GEZDGNBVGY3TQOJQGEZA&algorithm=SHA256&digits=8", 59))
        assertNull(totp("otpauth://totp/x?period=0&secret=$seed", 59))
        assertNull(totp("!", 59))
        assertNull(totp("otpauth://hotp/x?secret=$seed", 59))
    }
}
