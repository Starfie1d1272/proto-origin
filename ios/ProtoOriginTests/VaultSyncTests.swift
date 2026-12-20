import CryptoKit
import XCTest
@testable import ProtoOrigin

final class VaultSyncTests: XCTestCase {
    private let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    private let vault = UUID().uuidString.lowercased()

    private func remote(_ record: VaultRecord, version: Int) throws -> RelayRemoteRecord {
        try RelayRemoteRecord(id: record.id, version: version, body: record.seal(vault: vault, key: key), source: "peer")
    }

    func testDemandApprovalBindsScopeAndTime() throws {
        let data = Data(#"{"client":"Codex","tool":"forward_http","summary":"GET /issues","scopes":["exact","method"],"max_minutes":15,"cooldown":60}"#.utf8)
        let request = try JSONDecoder().decode(DemandApproval.self, from: data)
        let reply = try request.decision(approved: true, minutes: 5, scope: "method", denialSeconds: nil)
        XCTAssertEqual(reply["kind"] as? String, "approval_decision")
        XCTAssertEqual(reply["scope"] as? String, "method")
        XCTAssertEqual(reply["minutes"] as? Int, 5)
        let denied = try request.decision(approved: false, minutes: 0, scope: "exact", denialSeconds: 300)
        XCTAssertEqual(denied["scope"] as? String, "once")
        XCTAssertEqual(denied["cooldown"] as? Int, 300)
        XCTAssertThrowsError(try request.decision(approved: true, minutes: 16, scope: "exact", denialSeconds: nil))
        XCTAssertThrowsError(try request.decision(approved: true, minutes: 5, scope: "site", denialSeconds: nil))
    }

    func testAllTemplateRolesAndFieldsSurviveInterchange() throws {
        for template in TemplateDefinition.catalog {
            var entry = VaultEntry.draft(template)
            entry.name = "sample"
            entry.alias = "local"
            entry.expires = 2_000_000_000
            if entry.kind == "custom" {
                entry.fields.append(VaultField(id: UUID().uuidString.lowercased(), label: "自定义", mode: "secret", value: ""))
            }
            for i in entry.fields.indices { entry.fields[i].value = "sample" }
            try entry.validate(editing: true)
            let decoded = try remote(.item(entry), version: 1).open(vault: vault, key: key)
            XCTAssertEqual(decoded, .item(entry))
            XCTAssertEqual(entry.templateId, template.id)
            if template.tag != nil {
                XCTAssertEqual(entry.fields.compactMap { $0.role?.field.key }, template.fields.map(\.key))
            }
        }
    }

    func testInflightRetryKeepsOpAndConcurrentEdit() throws {
        var data = VaultPayload.empty()
        try data.saveCategory(id: nil, name: "original")
        let change = try XCTUnwrap(data.prepareUpload(vault: vault, key: key))
        try data.saveCategory(id: change.id, name: "edited")
        let persisted = try JSONEncoder().encode(data)
        var reloaded = try JSONDecoder().decode(VaultPayload.self, from: persisted)
        XCTAssertEqual(try reloaded.prepareUpload(vault: vault, key: key), change)
        XCTAssertTrue(reloaded.journal.dirty.contains(change.id))
        XCTAssertEqual(reloaded.categoryName(change.id), "edited")
    }

    func testConflictPreservesBothSidesAndDeletionCannotBeUndone() throws {
        var data = VaultPayload.empty()
        var entry = VaultEntry.draft(try XCTUnwrap(TemplateDefinition.catalog.first { $0.id == "token" }))
        entry.name = "local"
        entry.fields[0].value = "sample"
        data.apply(.item(entry))
        data.journal.dirty.insert(entry.id)
        var other = entry
        other.name = "other"
        try data.receive(remote(.item(other), version: 4), vault: vault, key: key)
        XCTAssertEqual(data.entries.first, entry)
        XCTAssertEqual(data.journal.conflicts[entry.id], .item(other))
        try data.receive(remote(.deleted(entry.id), version: 3), vault: vault, key: key)
        XCTAssertTrue(data.entries.isEmpty)
        XCTAssertTrue(data.journal.conflicts.isEmpty)
        XCTAssertEqual(try data.prepareUpload(vault: vault, key: key)?.base, 4)
        try data.receive(remote(.item(other), version: 5), vault: vault, key: key)
        XCTAssertTrue(data.entries.isEmpty)
    }

    func testRemoteRenameDeleteAndInvalidRecord() throws {
        var data = VaultPayload.empty()
        var category = VaultCategory(id: UUID().uuidString.lowercased(), name: "test")
        try data.receive(remote(.category(category), version: 1), vault: vault, key: key)
        category.name = "new"
        try data.receive(remote(.category(category), version: 2), vault: vault, key: key)
        XCTAssertEqual(data.categoryName(category.id), "new")
        category.deleted = true
        try data.receive(remote(.category(category), version: 3), vault: vault, key: key)
        XCTAssertEqual(data.visibleCategories.count, 1)
        XCTAssertEqual(data.visibleCategoryID(category.id), VaultCategory.unassigned)
        let corrupt = RelayRemoteRecord(id: category.id, version: 4, body: "invalid", source: "peer")
        XCTAssertThrowsError(try data.receive(corrupt, vault: vault, key: key))
        XCTAssertEqual(data.journal.versions[category.id], 3)
    }

    func testLegacyEncryptedLibraryPreservesOfflineChanges() throws {
        let id = UUID().uuidString.lowercased()
        let old: [String: Any] = [
            "vaultName": "旧库", "folders": ["未分类", "个人账号"], "devices": [], "auditLogs": [], "relayEndpoint": "",
            "pushContinuityEnabled": true, "remoteApprovalEnabled": true, "idleLockMinutes": 5,
            "clipboardClearSeconds": 30, "trashRetentionDays": 30,
            "entries": [["id": id, "title": "GitHub 2FA 令牌", "templateId": "token", "folder": "个人账号",
                         "fields": ["token": "local"], "notes": "", "remoteVersion": 3, "updatedAt": "2026-12-01T12:00:00Z"]]
        ]
        let salt = Data(repeating: 1, count: 16)
        let password = "fixture"
        var digest = Data(SHA256.hash(data: salt + Data(password.utf8)))
        for _ in 0..<2048 { digest = Data(SHA256.hash(data: digest + salt)) }
        let oldKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: digest), salt: salt,
                                           info: Data("protoorigin-ios-vault-v1".utf8), outputByteCount: 32)
        let sealed = try ChaChaPoly.seal(JSONSerialization.data(withJSONObject: old), using: oldKey)
        let envelope = EncryptedVaultEnvelope(version: 1, saltBase64: salt, sealedPayloadBase64: sealed.combined, bioWrappedVaultKeyBase64: nil)
        var (data, _) = try envelope.open(password: password)
        var other = try XCTUnwrap(data.entries.first)
        XCTAssertEqual(data.categoryName(other.category), "个人账号")
        other.fields[0].value = "remote"
        try data.receive(remote(.item(other), version: 3), vault: vault, key: key)
        XCTAssertEqual(data.entries[0].fields[0].value, "local")
        XCTAssertEqual(data.journal.conflicts[id], .item(other))
    }

    func testInvalidEndpointAndUnsupportedOTPParametersAreRejected() throws {
        for url in ["http://10.0.0.1", "https://user:pass@localhost", "https://localhost?secret=1", "https://localhost/#x"] {
            XCTAssertNil(RelaySyncService.normalizeRelayURL(url))
        }
        let input = "otpauth://totp/sample?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZA&digits=8&algorithm=SHA256"
        XCTAssertEqual(TOTPGenerator.generate(secretInput: input, now: Date(timeIntervalSince1970: 59))?.code, "46119246")
        XCTAssertNil(TOTPGenerator.generate(secretInput: input + "&period=0"))
        XCTAssertNil(TOTPGenerator.generate(secretInput: "AAAA", digits: 100))
        XCTAssertNil(TOTPGenerator.generate(secretInput: "otpauth://hotp/example?secret=AAAA"))
    }

    @MainActor
    func testFailedWriteKeepsLastSavedState() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CryptoVaultStore(storageDirectory: root)
        let vm = VaultViewModel(store: store)
        vm.createInitialVault(masterPassword: "fixture", vaultName: "vault")
        XCTAssertTrue(vm.isUnlocked)
        let saved = root.appending(path: "original")
        try FileManager.default.moveItem(at: store.vaultFileURL, to: saved)
        try FileManager.default.createDirectory(at: store.vaultFileURL, withIntermediateDirectories: false)
        XCTAssertFalse(vm.update { try $0.saveCategory(id: nil, name: "unsaved") })
        XCTAssertTrue(vm.payload.categories.isEmpty)
        XCTAssertNotNil(vm.statusToast)
        let envelope = try EncryptedVaultEnvelope.read(Data(contentsOf: saved))
        XCTAssertTrue(try envelope.open(password: "fixture").0.categories.isEmpty)
    }

    func testBackupRejectsTamperingAndUnknownVersion() throws {
        let keys = try VaultKeys.fresh(password: "fixture")
        let original = VaultPayload.empty()
        let backup = try VaultBackup.export(original, keys: keys)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: backup) as? [String: Any])
        object["recovery_wrap"] = ["format": 1, "body": "wrong"]
        let modified = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try VaultBackup.restore(modified, credential: .password("fixture")))
        let envelope = EncryptedVaultEnvelope(version: 99, saltBase64: keys.salt,
                                              sealedPayloadBase64: Data(), bioWrappedVaultKeyBase64: nil)
        XCTAssertThrowsError(try EncryptedVaultEnvelope.read(JSONEncoder().encode(envelope)))
    }
}
