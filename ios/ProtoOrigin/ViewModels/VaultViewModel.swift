import CryptoKit
import Foundation
import Observation
import SwiftUI
import UIKit

enum MainTab: Hashable {
    case items, categories, sync, settings
}

@MainActor @Observable
final class VaultViewModel {
    var themeMode: AppThemeMode = .dark {
        didSet { UserDefaults.standard.set(themeMode.rawValue, forKey: "po_theme") }
    }
    var language: AppLanguage = .zhCN {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "po_lang") }
    }

    private(set) var store: CryptoVaultStore
    private(set) var vaultIDs: [String] = []
    private(set) var payload = VaultPayload.empty()
    private var keys: VaultKeys?
    private(set) var generation = UUID()
    var isUnlocked: Bool { keys != nil }
    var autoFaceIDEnabled: Bool { keys?.wrapped != nil }
    var needsInitialSetup = false
    var isAuthenticatingFaceID = false
    private(set) var canRetryFaceID = false
    private var attemptedAutoUnlock = false
    private var lastInteraction = Date()
    var authError: String?
    var masterPasswordInput = ""
    var showMasterPassword = false

    var selectedTab: MainTab = .items
    var searchText = ""
    var selectedGroupFilter: TemplateGroup?
    var selectedFolderFilter: String?
    var showTemplatePicker = false
    var editingTemplate: TemplateDefinition?
    var editingExistingEntry: VaultEntry?
    var showAuditLogSheet = false
    var statusToast: String?
    var relayReachable: Bool?
    var relayStatusDetail: String?
    var pendingUntrustedCert: (host: String, sha256: String)?
    var isSyncingNow = false
    var isClaiming = false
    var pendingApprovals: [PendingApproval] = []
    var remoteGrants: [RemoteGrant] = []
    let templates = TemplateDefinition.catalog
    let clipboard = ClipboardService()
    let relay = RelaySyncService()
    var bioAuth: BiometricAuthService { BiometricAuthService(vaultID: store.id) }

    init(store: CryptoVaultStore = CryptoVaultStore()) {
        self.store = store
        themeMode = AppThemeMode(rawValue: UserDefaults.standard.string(forKey: "po_theme") ?? "") ?? .dark
        language = AppLanguage(rawValue: UserDefaults.standard.string(forKey: "po_lang") ?? "") ?? .zhCN
        do {
            vaultIDs = try store.vaultIDs()
            if let saved = UserDefaults.standard.string(forKey: "po_vault"), vaultIDs.contains(saved) {
                self.store.id = saved
            } else if let first = vaultIDs.first {
                self.store.id = first
            }
            needsInitialSetup = vaultIDs.isEmpty
        } catch {
            authError = error.localizedDescription
        }
    }

    var palette: EndfieldPalette {
        switch themeMode {
        case .dark: .dark
        case .light: .light
        case .system: UITraitCollection.current.userInterfaceStyle == .dark ? .dark : .light
        }
    }

    var activeEntries: [VaultEntry] { payload.entries.filter { !$0.trashed } }
    var trashedEntries: [VaultEntry] { payload.entries.filter(\.trashed) }

    var filteredEntries: [VaultEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return activeEntries.filter { entry in
            if let folder = selectedFolderFilter, payload.visibleCategoryID(entry.category) != folder { return false }
            let tpl = template(for: entry.templateId)
            if let group = selectedGroupFilter, tpl?.group != group { return false }
            return q.isEmpty || [entry.name, entry.alias, entry.notes, payload.categoryName(entry.category),
                                 tpl?.keywords, tpl?.localizedLabel(language)].contains { $0?.lowercased().contains(q) == true }
                || entry.fields.contains { !$0.isSecret && $0.value?.lowercased().contains(q) == true }
        }
    }

    func template(for id: String) -> TemplateDefinition? { templates.first { $0.id == id } }

    func selectVault(_ id: String?) {
        if isUnlocked { lockVault() }
        generation = UUID()
        canRetryFaceID = false
        needsInitialSetup = id == nil
        if let id { store.id = id }
        masterPasswordInput = ""
        authError = nil
        attemptedAutoUnlock = false
    }

    private func activate(_ original: VaultPayload, keys: VaultKeys, action: String, newVault: Bool) throws {
        var destination = store
        if newVault && (store.hasExistingVault || !vaultIDs.isEmpty) { destination.id = UUID().uuidString.lowercased() }
        var data = original
        data.purgeExpiredTrash()
        data.log(action)
        try destination.save(payload: data, keys: keys)
        if newVault { vaultIDs.append(destination.id) }
        store = destination
        UserDefaults.standard.set(store.id, forKey: "po_vault")
        generation = UUID()
        self.keys = keys
        payload = data
        needsInitialSetup = false
        authError = nil
        masterPasswordInput = ""
        showMasterPassword = false
        lastInteraction = Date()
    }

    func createInitialVault(masterPassword: String, vaultName: String) {
        do {
            var data = VaultPayload.empty()
            let name = vaultName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { data.vaultName = name }
            try activate(data, keys: .fresh(password: masterPassword), action: "CREATE_VAULT", newVault: true)
        } catch {
            authError = error.localizedDescription
        }
    }

    func handleScenePhaseChange(_ phase: ScenePhase) {
        if phase == .background {
            attemptedAutoUnlock = false
        } else if phase == .active {
            if isUnlocked {
                checkIdleLock()
            } else if !needsInitialSetup && !attemptedAutoUnlock {
                attemptedAutoUnlock = true
                Task { await triggerAutoFaceIDUnlock() }
            }
        }
    }

    func recordActivity() { lastInteraction = Date() }

    func checkIdleLock(now: Date = Date()) {
        if isUnlocked, payload.idleLockMinutes > 0,
           now.timeIntervalSince(lastInteraction) >= TimeInterval(payload.idleLockMinutes) * 60 {
            lockVault()
        }
    }

    func triggerAutoFaceIDUnlock() async {
        guard !isUnlocked, !needsInitialSetup, !isAuthenticatingFaceID else { return }
        let session = generation
        isAuthenticatingFaceID = true
        defer { isAuthenticatingFaceID = false }
        do {
            let envelope = try store.load()
            guard envelope.version == 2, envelope.bioWrappedVaultKeyBase64 != nil else { return }
            canRetryFaceID = true
            let context = try await bioAuth.evaluateFaceID(reason: "解锁 ProtoOrigin 本地保险库")
            guard session == generation else { return }
            let (data, keys) = try envelope.open(wrappingKey: bioAuth.unlock(using: context))
            try activate(data, keys: keys, action: "UNLOCK_FACEID", newVault: false)
        } catch {
            if session == generation { authError = error.localizedDescription }
        }
    }

    func unlockWithMasterPassword() {
        do {
            let (data, keys) = try store.load().open(password: masterPasswordInput)
            try activate(data, keys: keys, action: "UNLOCK_PASSWORD", newVault: false)
        } catch {
            authError = error.localizedDescription
        }
    }

    func lockVault() {
        var data = payload
        data.log("LOCK_VAULT")
        do {
            if let keys { try store.save(payload: data, keys: keys) }
        } catch {
            authError = error.localizedDescription
        }
        generation = UUID()
        canRetryFaceID = autoFaceIDEnabled
        keys = nil
        payload = .empty()
        editingExistingEntry = nil
        editingTemplate = nil
        selectedGroupFilter = nil
        selectedFolderFilter = nil
        selectedTab = .items
        searchText = ""
        showTemplatePicker = false
        showAuditLogSheet = false
        masterPasswordInput = ""
        showMasterPassword = false
        relayReachable = nil
        relayStatusDetail = nil
        pendingUntrustedCert = nil
        pendingApprovals = []
        remoteGrants = []
        statusToast = nil
        clipboard.clearBanner()
        attemptedAutoUnlock = true
    }

    /// 所有普通修改先写临时副本，原子落盘后再发布给视图，失败时仍保留上次成功状态。
    func save(_ data: VaultPayload, action: String? = nil) throws {
        guard let keys else { throw VaultError("保险库已锁定") }
        var next = data
        if let action { next.log(action) }
        try store.save(payload: next, keys: keys)
        payload = next
        if let selectedFolderFilter, !next.visibleCategories.contains(where: { $0.id == selectedFolderFilter }) {
            self.selectedFolderFilter = nil
        }
    }

    @discardableResult
    func update(_ action: String? = nil, _ edit: (inout VaultPayload) throws -> Void) -> Bool {
        do {
            var next = payload
            try edit(&next)
            try save(next, action: action)
            return true
        } catch {
            showToast(error.localizedDescription)
            return false
        }
    }

    func upsertEntry(_ item: VaultEntry, replacing original: VaultEntry?) throws {
        try item.validate(editing: true)
        if let category = item.category, !payload.categories.contains(where: { $0.id == category && !$0.deleted }) {
            throw VaultError("分类已删除，请重新选择")
        }
        var next = payload
        if let original, next.entries.first(where: { $0.id == original.id }) != original {
            throw VaultError("编辑期间条目已变更，请重新打开核对")
        }
        next.apply(.item(item))
        next.journal.dirty.insert(item.id)
        try save(next, action: original == nil ? "CREATE_ITEM" : "UPDATE_ITEM")
    }

    @discardableResult
    func setTrashed(_ entry: VaultEntry, trashed: Bool) -> Bool {
        update(trashed ? "TRASH_ITEM" : "RESTORE_ITEM") { data in
            guard let i = data.entries.firstIndex(where: { $0.id == entry.id }) else { throw VaultError("条目不存在") }
            data.entries[i].trashed = trashed
            data.entries[i].trashed_at = trashed ? Int64(Date().timeIntervalSince1970) : nil
            data.modified[entry.id] = Date()
            data.journal.dirty.insert(entry.id)
        }
    }

    func emptyTrash() {
        let ids = Set(trashedEntries.map(\.id))
        if update("EMPTY_TRASH", { $0.purge(ids) }) { showToast("已清空回收站") }
    }

    func setAutoFaceID(_ enabled: Bool) async {
        guard var next = keys else { return }
        let session = generation
        do {
            if enabled {
                _ = try await bioAuth.evaluateFaceID(reason: "为本机保险库启用生物识别")
                guard session == generation else { return }
                try next.wrap(using: bioAuth.enroll())
            } else {
                next.wrapped = nil
            }
            var data = payload
            data.log("SETTING_FACEID")
            try store.save(payload: data, keys: next)
            keys = next
            payload = data
            if !enabled { try bioAuth.remove() }
        } catch {
            showToast(error.localizedDescription)
        }
    }

    func renameVault(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if update("RENAME_VAULT", { $0.vaultName = name }) { showToast("已更新保险库名称") }
    }

    func changeMasterPassword(currentPassword: String, newPassword: String) throws {
        guard let keys, try ProtoOriginCrypto.deriveKey(password: currentPassword, salt: keys.salt) == keys.key else {
            throw VaultStoreError.invalidPasswordOrCorrupted
        }
        let rotated = try VaultKeys.fresh(password: newPassword)
        var data = payload
        data.log("CHANGE_PASSWORD")
        try store.save(payload: data, keys: rotated)
        self.keys = rotated
        payload = data
        if keys.wrapped != nil {
            do { try bioAuth.remove() }
            catch { showToast("主密码已更新，但未能清除旧生物认证凭据") }
        }
    }

    func exportVaultSnapshotData() throws -> Data {
        guard let keys else { throw VaultError("保险库已锁定") }
        return try VaultBackup.export(payload, keys: keys)
    }

    func restoreFromSnapshot(data: Data, credential: RestoreCredential) throws {
        let (restored, keys) = try VaultBackup.restore(data, credential: credential)
        if isUnlocked { lockVault() }
        try activate(restored, keys: keys, action: "RESTORE_BACKUP", newVault: true)
    }

    func showToast(_ message: String) {
        statusToast = message
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if self?.statusToast == message { self?.statusToast = nil }
        }
    }
}
