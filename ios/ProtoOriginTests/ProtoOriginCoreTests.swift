import CryptoKit
import XCTest
@testable import ProtoOrigin

final class ProtoOriginCoreTests: XCTestCase {
    func testLoginClipboardPreservesValuesAndOmitsOtherFields() {
        var login = VaultEntry(kind: "login", name: "Example", notes: "private", fields: [
            VaultField(id: "password", label: "密码", mode: "secret", value: "  fixture! "),
            VaultField(id: "website", label: "站点", mode: "text", value: "https://example.test"),
            VaultField(id: "username", label: "账号", mode: "text", value: "示例@example.test")
        ])
        XCTAssertEqual(login.loginClipboardText(.zhCN), "账号：示例@example.test\n密码：  fixture! ")
        XCTAssertEqual(login.loginClipboardText(.en), "Username: 示例@example.test\nPassword:   fixture! ")
        login.trashed = true
        XCTAssertNil(login.loginClipboardText(.zhCN))
        login.trashed = false
        login.kind = "server"
        XCTAssertNil(login.loginClipboardText(.zhCN))
        login.kind = "login"
        login.fields.removeFirst()
        XCTAssertNil(login.loginClipboardText(.zhCN))
    }

    func testTOTPMatchesRFC6238SHA1Vector() {
        // RFC 6238 Test Vector: ASCII "12345678901234567890" -> Base32 "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
        // At t = 59s, SHA1 8-digit = 94287082, so 6-digit = 287082
        let date = Date(timeIntervalSince1970: 59)
        let res = TOTPGenerator.generate(secretInput: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", now: date, period: 30, digits: 6)
        XCTAssertNotNil(res)
        XCTAssertEqual(res?.code, "287082")
        XCTAssertEqual(res?.formatted, "287 082")
    }

    func testInitialPayloadHasZeroDemoData() {
        let initial = VaultPayload.empty()
        XCTAssertTrue(initial.entries.isEmpty)
        XCTAssertTrue(initial.auditLogs.isEmpty)
        XCTAssertTrue(initial.relayEndpoint.isEmpty)
        XCTAssertEqual(initial.devices.count, 1)
        XCTAssertTrue(initial.devices[0].isCurrentDevice)
    }

    func testVaultEncryptDecryptRoundtrip() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("po-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = CryptoVaultStore(storageDirectory: tmpDir)
        var original = VaultPayload.empty()
        original.entries = [VaultEntry(kind: "login", name: "Test Account", fields: [
            VaultField(id: "password", label: "密码", mode: "secret", value: "secret-password")
        ])]
        let wrappingKey = SymmetricKey(size: .bits256)
        var keys = try VaultKeys.fresh(password: "Strong!MasterPassword")
        try keys.wrap(using: wrappingKey)
        try store.save(payload: original, keys: keys)
        let envelope = try store.load()
        let (byPassword, _) = try envelope.open(password: "Strong!MasterPassword")
        XCTAssertEqual(byPassword.entries.first?.fields.first?.value, "secret-password")
        XCTAssertEqual(try envelope.open(wrappingKey: wrappingKey).0.vaultName, original.vaultName)
        XCTAssertThrowsError(try envelope.open(password: "WrongPassword"))
        XCTAssertThrowsError(try envelope.open(wrappingKey: SymmetricKey(size: .bits256)))
    }

    func testTemplatesJsonLoadsAll16Templates() throws {
        let templates = TemplateDefinition.catalog
        XCTAssertEqual(templates.count, 16)
        XCTAssertTrue(templates.contains { $0.id == "rsa" })
        XCTAssertTrue(templates.contains { $0.id == "totp" })
        XCTAssertNotNil(Bundle.main.url(forResource: "EndfieldByButan", withExtension: "ttf"))
    }

    func testPairingInviteRoundtripAndValidation() throws {
        let sampleFP = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        let invite = try RelaySyncService.makeInvite(relayURL: "https://relay.example.com/", fingerprint: sampleFP)
        XCTAssertTrue(invite.hasPrefix("po1:"))

        let parsed = try RelaySyncService.parseInvite(invite)
        XCTAssertEqual(parsed.relayURL, "https://relay.example.com")
        XCTAssertEqual(parsed.approverFingerprint, sampleFP)

        // Normalize fingerprint with colons, dashes, and spaces
        let normalized = try RelaySyncService.normalizeFingerprint("0123-4567:89AB CDEF 0123456789abcdef0123456789abcdef0123456789abcdef")
        XCTAssertEqual(normalized, sampleFP)

        XCTAssertThrowsError(try RelaySyncService.parseInvite("invalid:abc"))
        XCTAssertThrowsError(try RelaySyncService.normalizeFingerprint("deadbeef"))
    }

    func testBase64URLNoPadMatchesRelayProtocol() throws {
        let allowedChars = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")

        // 包含标准 Base64 会产出 '+'、'/'、'=' 的字节序列
        let sample = Data([0xfb, 0xff, 0xfe, 0x3f])
        let encoded = RelaySyncService.encodeBase64URLNoPad(sample)
        XCTAssertFalse(encoded.contains("+"))
        XCTAssertFalse(encoded.contains("/"))
        XCTAssertFalse(encoded.contains("="))
        XCTAssertTrue(encoded.unicodeScalars.allSatisfy { allowedChars.contains($0) })
        XCTAssertEqual(RelaySyncService.decodeBase64URLNoPad(encoded), sample)

        // 32 字节公钥也必须严格符合 [A-Za-z0-9_-]+ 且无填充
        let key32 = Data((0..<32).map { UInt8(($0 * 17 + 251) & 0xff) })
        let keyEncoded = RelaySyncService.encodeBase64URLNoPad(key32)
        XCTAssertEqual(keyEncoded.count, 43)
        XCTAssertTrue(keyEncoded.unicodeScalars.allSatisfy { allowedChars.contains($0) })
        XCTAssertEqual(RelaySyncService.decodeBase64URLNoPad(keyEncoded), key32)

        // 拒绝标准 Base64 符号与 '=' 填充，及非规范末尾编码
        XCTAssertNil(RelaySyncService.decodeBase64URLNoPad(sample.base64EncodedString()))
        XCTAssertNil(RelaySyncService.decodeBase64URLNoPad("ab+d"))
        XCTAssertNil(RelaySyncService.decodeBase64URLNoPad("ab/d"))
        XCTAssertNil(RelaySyncService.decodeBase64URLNoPad("AAAA="))

        // makeInvite 产出的 po1: 载荷同样需为 URL_SAFE_NO_PAD
        let sampleFP = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        let invite = try RelaySyncService.makeInvite(relayURL: "https://192.168.3.61:8743", fingerprint: sampleFP)
        let payloadPart = String(invite.dropFirst(4))
        XCTAssertTrue(payloadPart.unicodeScalars.allSatisfy { allowedChars.contains($0) })
        let parsed = try RelaySyncService.parseInvite(invite)
        XCTAssertEqual(parsed.relayURL, "https://192.168.3.61:8743")
        XCTAssertEqual(parsed.approverFingerprint, sampleFP)
    }

    func testXChaCha20Poly1305AndCryptoBoxInterop() throws {
        // 1. Test XChaCha20-Poly1305 record seal/unseal roundtrip with Rust-compatible AAD
        let vaultKey = Data((0..<32).map { UInt8($0) })
        let vaultId = "550e8400-e29b-41d4-a716-446655440000"
        let context = "record/11111111-1111-1111-1111-111111111111"
        let msg = Data(#"{"type":"item","data":{"id":"11111111-1111-1111-1111-111111111111","kind":"login","name":"Demo","fields":[]}}"#.utf8)

        let sealed = try ProtoOriginCrypto.sealWith(key32: vaultKey, vaultId: vaultId, context: context, plaintext: msg)
        let opened = try ProtoOriginCrypto.unsealWith(key32: vaultKey, vaultId: vaultId, context: context, bodyBase64: sealed)
        XCTAssertEqual(opened, msg)

        // Wrong context must fail AAD verification
        XCTAssertThrowsError(try ProtoOriginCrypto.unsealWith(key32: vaultKey, vaultId: vaultId, context: "record/wrong", bodyBase64: sealed))

        let recipientPriv = Curve25519.KeyAgreement.PrivateKey()
        let delivery = Data(#"{"device_id":"abc","token":"tok"}"#.utf8)
        let sealedBox = try ProtoOriginCrypto.sealCryptoBox(delivery, recipient: recipientPriv.publicKey)
        XCTAssertThrowsError(try ProtoOriginCrypto.unsealCryptoBox(sealed: sealedBox, recipientPrivateKey: .init()))
        let unsealed = try ProtoOriginCrypto.unsealCryptoBox(sealed: sealedBox, recipientPrivateKey: recipientPriv)
        XCTAssertEqual(unsealed, delivery)
    }

    func testAuditLogCapAndClear() {
        var data = VaultPayload.empty()
        for i in 0..<225 { data.log("TEST_\(i)") }
        XCTAssertEqual(data.auditLogs.count, 200)
        XCTAssertEqual(data.auditLogs.first?.actionCode, "TEST_224")
        XCTAssertEqual(data.auditLogs.last?.actionCode, "TEST_25")
    }

    @MainActor
    func testSettingsChangePasswordBackupRestoreAndTrashRetention() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CryptoVaultStore(storageDirectory: root)
        let vm = VaultViewModel(store: store)
        vm.createInitialVault(masterPassword: "old pass", vaultName: "工作库")
        var item = VaultEntry.draft(try XCTUnwrap(vm.template(for: "login")))
        item.name = "GitHub 2FA 令牌"
        item.fields[0].value = "Alice"
        item.fields[1].value = "secret"
        try vm.upsertEntry(item, replacing: nil)
        try vm.changeMasterPassword(currentPassword: "old pass", newPassword: "new pass")
        XCTAssertThrowsError(try store.load().open(password: "old pass"))
        let backup = try vm.exportVaultSnapshotData()
        let recovery = try VaultBackup.recoveryFile(vm.payload.backupIdentity)
        XCTAssertThrowsError(try VaultBackup.restore(backup, credential: .password("old pass")))
        XCTAssertThrowsError(try VaultBackup.restore(backup, credential: .recovery(Data(), newPassword: "reset")))
        XCTAssertEqual(try VaultBackup.restore(backup, credential: .password("new pass")).0.entries, [item])
        try vm.restoreFromSnapshot(data: backup, credential: .recovery(recovery, newPassword: "reset"))
        XCTAssertEqual(vm.vaultIDs.count, 2)
        XCTAssertThrowsError(try vm.store.load().open(password: "new pass"))
        XCTAssertNil(vm.payload.syncSession)
        vm.editingExistingEntry = item
        vm.searchText = "private"
        vm.lockVault()
        XCTAssertTrue(vm.payload.entries.isEmpty)
        XCTAssertNil(vm.editingExistingEntry)
        XCTAssertTrue(vm.searchText.isEmpty)
        vm.masterPasswordInput = "reset"
        vm.unlockWithMasterPassword()
        XCTAssertEqual(vm.activeEntries, [item])
        vm.setTrashed(item, trashed: true)
        XCTAssertEqual(vm.trashedEntries.count, 1)
        vm.update { data in
            data.entries[0].trashed_at = 1
            data.purgeExpiredTrash()
        }
        XCTAssertTrue(vm.trashedEntries.isEmpty)
        vm.renameVault("新库")
        vm.checkIdleLock(now: Date().addingTimeInterval(301))
        XCTAssertFalse(vm.isUnlocked)
        XCTAssertEqual(try store.load().open(password: "new pass").0.entries, [item])
    }

    @MainActor
    func testCategoryRenameDeleteAndReloadKeepItemsAndTrash() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let vm = VaultViewModel(store: CryptoVaultStore(storageDirectory: root))
        vm.createInitialVault(masterPassword: "fixture", vaultName: "vault")
        XCTAssertTrue(vm.update { try $0.saveCategory(id: nil, name: "工作") })
        let id = try XCTUnwrap(vm.payload.categories.first?.id)
        vm.selectedFolderFilter = id
        for i in 0...1 {
            var item = VaultEntry.draft(try XCTUnwrap(vm.template(for: "token")))
            item.category = id
            item.name = "Item \(i)"
            item.fields[0].value = "value"
            try vm.upsertEntry(item, replacing: nil)
            if i == 0 { vm.setTrashed(item, trashed: true) }
        }
        XCTAssertTrue(vm.update { try $0.saveCategory(id: id, name: "  凭证  ") })
        XCTAssertEqual(vm.payload.categoryName(id), "凭证")
        XCTAssertEqual(vm.filteredEntries.count, 1)
        XCTAssertFalse(vm.update { try $0.saveCategory(id: id, name: " ") })
        XCTAssertTrue(vm.update { try $0.saveCategory(id: VaultCategory.unassigned, name: "待归档") })
        XCTAssertFalse(vm.update { try $0.deleteCategory(VaultCategory.unassigned) })
        XCTAssertTrue(vm.update { try $0.deleteCategory(id) })
        XCTAssertNil(vm.selectedFolderFilter)
        vm.lockVault()
        vm.masterPasswordInput = "fixture"
        vm.unlockWithMasterPassword()
        XCTAssertEqual(vm.payload.visibleCategories.map(\.name), ["待归档"])
        XCTAssertEqual(vm.trashedEntries.count, 1)
        XCTAssertEqual(vm.activeEntries.count, 1)
        XCTAssertTrue(vm.payload.entries.allSatisfy { $0.category == nil })
        XCTAssertTrue(vm.payload.journal.dirty.contains(id))
        XCTAssertEqual(vm.payload.journal.dirty.count, 3)
    }
}
