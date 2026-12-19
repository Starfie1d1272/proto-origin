package com.protoorigin.android

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.BeforeClass
import org.junit.Test
import java.io.File
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

class BackupTest {
    companion object {
        @BeforeClass
        @JvmStatic
        fun setup() {
            val templates = listOf(File("../../ui/templates.json"), File("ui/templates.json"))
                .first { it.isFile }
            Templates.load(templates.readText(Charsets.UTF_8))
        }
    }

    @Test
    fun passwordAndRecoveryRestoreSameRecordsWithFreshIdentity() {
        val original = fixture()
        val keys = keys("original pass")
        val exported = Backup.export(original, keys)
        val byPassword = Backup.restore(exported, "original pass")
        val byRecovery = Backup.restore(exported, "new password", Backup.credential(original))
        assertEquals(original.entries, byPassword.first.entries)
        assertEquals(original.categories, byPassword.first.categories)
        assertEquals(original.entries, byRecovery.first.entries)
        assertEquals(original.categories, byRecovery.first.categories)
        assertArrayEquals(keys.key, byPassword.second.key)
        assertArrayEquals(Crypto.derive("new password".toByteArray(), byRecovery.second.salt), byRecovery.second.key)
        assertNotEquals(original.backupId, byPassword.first.backupId)
        assertNotEquals(original.recovery, byPassword.first.recovery)
        assertNull(byPassword.first.session)
        assertNull(byPassword.first.pairing)
        assertTrue(byPassword.first.devices.isEmpty())
        assertTrue(byPassword.first.journal.versions.isEmpty())
        assertEquals("恢复的保险库", byPassword.first.name)
    }

    @Test
    fun allSixteenTemplatesKeepFieldIdsAndValuesThroughBackup() {
        val entries = Templates.all.map { template ->
            val draft = template.draft()
            draft.copy(name = template.id, fields = if (draft.fields.isEmpty()) listOf(Field(uuid(), "自定义字段", "secret", "test-value")) else draft.fields.map { it.copy(value = "test-value") })
        }
        assertEquals(16, entries.size)
        val original = Vault(entries = entries)
        val restored = Backup.restore(Backup.export(original, keys("full templates")), "full templates").first
        assertEquals(entries.associateBy { it.id }, restored.entries.associateBy { it.id })
        assertEquals(Templates.all.map { it.id }.toSet(), restored.entries.map { it.templateId }.toSet())
    }

    @Test
    fun exportDoesNotContainNamesSecretsOrDeviceSessions() {
        val original = fixture().copy(endpoint = "https://private-relay.invalid", logs = listOf(LogEntry("LOCAL_ONLY")))
        val exported = Backup.export(original, keys("sample password")).toString(Charsets.UTF_8)
        assertFalse(exported.contains("sample-secret"))
        assertFalse(exported.contains("个人资料"))
        assertFalse(exported.contains("private-relay"))
        assertFalse(exported.contains("LOCAL_ONLY"))
        assertFalse(exported.contains("syncSession"))
    }

    @Test
    fun wrongPasswordAndWrongRecoveryFail() {
        val original = fixture()
        val bytes = Backup.export(original, keys("correct password"))
        assertThrows(Exception::class.java) { Backup.restore(bytes, "wrong password") }
        assertThrows(Exception::class.java) { Backup.restore(bytes, "new password", Backup.credential(Vault())) }
        val credential = json.parseToJsonElement(Backup.credential(original).toString(Charsets.UTF_8)).jsonObject
        val wrongKind = JsonObject(credential + ("kind" to JsonPrimitive("unexpected")))
        assertThrows(Exception::class.java) { Backup.restore(bytes, "new password", wrongKind.toString().toByteArray()) }
    }

    @Test
    fun eitherRestoreRouteAuthenticatesBothPasswordWraps() {
        val original = fixture()
        val bytes = Backup.export(original, keys("correct password"))
        val root = json.parseToJsonElement(bytes.toString(Charsets.UTF_8)).jsonObject
        val recoveryWrap = root.getValue("recovery_wrap").jsonObject
        val damagedRecovery = JsonObject(root + ("recovery_wrap" to JsonObject(recoveryWrap + ("body" to JsonPrimitive("changed")))))
        assertThrows(Exception::class.java) { Backup.restore(damagedRecovery.toString().toByteArray(), "correct password") }
        val passwordWrap = root.getValue("password_wrap").jsonObject
        val damagedPassword = JsonObject(root + ("password_wrap" to JsonObject(passwordWrap + ("body" to JsonPrimitive("changed")))))
        assertThrows(Exception::class.java) {
            Backup.restore(damagedPassword.toString().toByteArray(), "replacement password", Backup.credential(original))
        }
    }

    @Test
    fun duplicateRecordIdsAndInnerIdentityMismatchFail() {
        val original = fixture()
        val bytes = Backup.export(original, keys("correct password"))
        val root = json.parseToJsonElement(bytes.toString(Charsets.UTF_8)).jsonObject
        val wrap = root.getValue("password_wrap").jsonObject
        val derived = Crypto.derive("correct password".toByteArray(), unb64(wrap.getValue("salt").jsonPrimitive.content))
        val id = root.getValue("id").jsonPrimitive.content
        val backupId = root.getValue("backup_id").jsonPrimitive.content
        val contentKey = Crypto.open(derived, id, "wrap/password", wrap.getValue("body").jsonPrimitive.content)
        val snapshot = json.parseToJsonElement(Crypto.open(contentKey, id, "backup/$backupId", root.getValue("body").jsonPrimitive.content)
            .toString(Charsets.UTF_8)).jsonObject
        val records = snapshot.getValue("records").jsonArray
        val duplicated = JsonObject(snapshot + ("records" to JsonArray(records + records.first())))
        val newBody = Crypto.seal(contentKey, id, "backup/$backupId", duplicated.toString().toByteArray())
        val changed = JsonObject(root + ("body" to JsonPrimitive(newBody)))
        assertThrows(Exception::class.java) { Backup.restore(changed.toString().toByteArray(), "correct password") }
        val alteredId = JsonObject(snapshot + ("id" to JsonPrimitive(uuid())))
        val changedBody = Crypto.seal(contentKey, id, "backup/$backupId", alteredId.toString().toByteArray())
        val changedEnvelope = JsonObject(root + ("body" to JsonPrimitive(changedBody)))
        assertThrows(Exception::class.java) { Backup.restore(changedEnvelope.toString().toByteArray(), "correct password") }
        derived.fill(0)
        contentKey.fill(0)
    }

    @Test
    fun negativeVersionsAndUnknownEnvelopeVersionFail() {
        val original = fixture()
        val entry = original.entries.first()
        assertThrows(Exception::class.java) {
            Backup.export(original.copy(journal = Journal(versions = mapOf(entry.id to -1))), keys("password"))
        }
        val unknown = """{"version":3,"saltBase64":"","sealedPayloadBase64":""}""".toByteArray()
        assertThrows(Exception::class.java) { Backup.restore(unknown, "password") }
    }

    @Test
    fun legacyV2ImportsContentsAndDropsOldDeviceMaterial() {
        val original = fixture()
        val keys = keys(" current password ")
        val payload = buildJsonObject {
            put("vaultName", "原 iOS 库")
            put("entries", json.encodeToJsonElement(original.entries))
            put("categories", json.encodeToJsonElement(original.categories))
            put("unassignedName", "默认分组")
            put("modified", buildJsonObject { put(original.entries.first().id, "2026-12-12T03:00:00Z") })
            put("syncSession", buildJsonObject { put("token", "MUST_NOT_IMPORT") })
            put("journal", buildJsonObject { put("cursor", "MUST_NOT_IMPORT") })
        }
        val bytes = legacyEnvelope(2, keys.salt, keys.key, payload)
        val restored = Backup.restore(bytes, " current password ")
        assertEquals(original.entries, restored.first.entries)
        assertEquals(original.categories, restored.first.categories)
        assertEquals("默认分组", restored.first.unassigned)
        assertEquals(1797044400L, restored.first.modified[original.entries.first().id])
        assertNull(restored.first.session)
        assertNull(restored.first.pairing)
        assertEquals("", restored.first.endpoint)
        assertTrue(restored.first.journal.versions.isEmpty())
        assertArrayEquals(keys.key, restored.second.key)
        assertThrows(Exception::class.java) { Backup.restore(bytes, "current password") }
        assertThrows(Exception::class.java) { Backup.restore(bytes, "new password", Backup.credential(original)) }
    }

    @Test
    fun legacyV1MigratesFoldersAndPreservesTaggedFieldIds() {
        val template = Templates.get("totp")
        val draft = template.draft()
        val id = uuid()
        val seedId = draft.fields.first { it.role?.key == "seed" }.id
        val extraId = uuid()
        val categoryId = uuid()
        val payload = buildJsonObject {
            put("vaultName", "旧版 iOS 库")
            put("folders", JsonArray(listOf(JsonPrimitive("工作"), JsonPrimitive("新增文件夹"))))
            put("categoryIdToName", buildJsonObject { put(categoryId, "工作") })
            put("entries", buildJsonArray {
                add(buildJsonObject {
                    put("id", id)
                    put("templateId", "totp")
                    put("title", "旧口令")
                    put("folder", "工作")
                    put("notes", "原备注")
                    put("updatedAt", "2026-12-12T03:00:00Z")
                    put("deletedAt", "2026-12-12T04:00:00Z")
                    put("fields", buildJsonObject { put("seed", "JBSWY3DPEHPK3PXP"); put("额外信息", "secret") })
                    put("fieldIdMap", buildJsonObject {
                        template.fields.zip(draft.fields).forEach { (definition, field) -> put(definition.key, field.id) }
                        put("额外信息", extraId)
                    })
                })
            })
        }
        val salt = Crypto.random(16)
        val oldKey = Crypto.legacyKey("old password".toByteArray(), salt)
        val bytes = legacyEnvelope(1, salt, oldKey, payload)
        val restored = Backup.restore(bytes, " old password ").first
        assertEquals("旧版 iOS 库", restored.name)
        assertEquals(setOf("工作", "新增文件夹"), restored.categories.map { it.name }.toSet())
        assertEquals(categoryId, restored.entries.single().category)
        assertEquals(seedId, restored.entries.single().fields.first { it.role?.key == "seed" }.id)
        assertEquals("totp", restored.entries.single().templateId)
        assertTrue(restored.entries.single().trashed)
        assertEquals(1797048000L, restored.entries.single().trashed_at)
        val hex = oldKey.joinToString("") { "%02x".format(it.toInt() and 255) }
        val oldCredential = "PROTOORIGIN-RECOVERY-V1\nkey=$hex\n".toByteArray()
        val byRecovery = Backup.restore(bytes, "replacement password", oldCredential)
        assertEquals(restored.entries, byRecovery.first.entries)
        assertArrayEquals(Crypto.derive("replacement password".toByteArray(), byRecovery.second.salt), byRecovery.second.key)
        oldKey.fill(0)
    }

    @Test
    fun readsSwiftCryptoKitV1FixtureAndKdfVector() {
        val expectedKey = unb64("WI2OE1999hd3BknKp2bz0AnluDyttC4+DgBKq2dEp7g=")
        assertArrayEquals(expectedKey, Crypto.legacyKey("old password".toByteArray(), ByteArray(16) { it.toByte() }))
        // 此固定样本由本机 Swift CryptoKit 的 HKDF 和 ChaChaPoly 独立生成。
        val envelope = buildJsonObject {
            put("version", 1)
            put("saltBase64", "AAECAwQFBgcICQoLDA0ODw==")
            put("sealedPayloadBase64", "EBESExQVFhcYGRobaNYlSeKTFkrGtTZScPMckNW4/c/HRcncaTT9PJxwnTEqbNJzk6SMIb/JefNiqTVeliU24CXCgc5o4qOyaTx6A30XX1To7w==")
        }.toString().toByteArray()
        val result = Backup.restore(envelope, "old password")
        assertEquals("Swift 导出", result.first.name)
        assertTrue(result.first.entries.isEmpty())
        assertNull(result.first.session)
        assertFalse(expectedKey.contentEquals(result.second.key))
        expectedKey.fill(0)
    }

    @Test
    fun tombstonesAndTrashSurvivePortableRestore() {
        val original = fixture()
        val deadId = uuid()
        val trashed = original.entries.first().copy(trashed = true, trashed_at = 1797044400)
        val vault = original.copy(entries = listOf(trashed), journal = Journal(tombstones = setOf(deadId)))
        val restored = Backup.restore(Backup.export(vault, keys("safe password")), "safe password").first
        assertTrue(restored.entries.single().trashed)
        assertEquals(1797044400L, restored.entries.single().trashed_at)
        assertEquals(setOf(deadId), restored.journal.tombstones)
    }

    private fun fixture(): Vault {
        val category = Category(name = "个人资料")
        val draft = Templates.get("login").draft()
        val entry = draft.copy(name = "个人账户", category = category.id,
            fields = draft.fields.map { it.copy(value = "sample-secret") })
        return Vault(name = "测试库", entries = listOf(entry), categories = listOf(category))
    }

    private fun keys(password: String): Keys {
        val salt = Crypto.random(16)
        return Keys(Crypto.derive(password.toByteArray(), salt), salt)
    }

    // 通过 JVM 的 ChaCha20-Poly1305 生成 iOS combined 布局，独立验证 Rust 读取路径。
    private fun legacyEnvelope(version: Int, salt: ByteArray, key: ByteArray, payload: JsonObject): ByteArray {
        val nonce = Crypto.random(12)
        val cipher = Cipher.getInstance("ChaCha20-Poly1305")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "ChaCha20"), IvParameterSpec(nonce))
        val sealed = nonce + cipher.doFinal(payload.toString().toByteArray(Charsets.UTF_8))
        return buildJsonObject {
            put("version", version)
            put("saltBase64", b64(salt))
            put("sealedPayloadBase64", b64(sealed))
        }.toString().toByteArray(Charsets.UTF_8)
    }
}
