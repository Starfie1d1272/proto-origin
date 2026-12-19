import Foundation
import UIKit

extension VaultViewModel {
    func relayFailure(_ error: Error) {
        relayReachable = false
        relayStatusDetail = error.localizedDescription
        if case RelayAPIError.untrustedCertificate(let host, let sha256) = error {
            pendingUntrustedCert = (host, sha256)
        }
    }

    func updateRelayEndpoint(_ input: String) async {
        guard payload.syncSession == nil, payload.activePairing == nil else {
            showToast("请先断开现有中继")
            return
        }
        guard let endpoint = RelaySyncService.normalizeRelayURL(input) else {
            showToast(PairingInviteError.invalidRelayURL.localizedDescription)
            return
        }
        if update("UPDATE_RELAY", { data in
            if endpoint != data.relayEndpoint { data.trustedRelayCertSHA256 = nil }
            data.relayEndpoint = endpoint
        }) { await triggerSyncNow() }
    }

    func disconnect() {
        if update("DISCONNECT", { data in
            data.relayEndpoint = ""
            data.trustedRelayCertSHA256 = nil
            data.syncSession = nil
            data.activePairing = nil
            data.devices = VaultPayload.empty().devices
            data.journal = SyncJournal()
            data.categories.removeAll { $0.deleted }
        }) {
            relayReachable = nil
            relayStatusDetail = nil
            pendingUntrustedCert = nil
            pendingApprovals = []
            remoteGrants = []
        }
    }

    func trustRelayCertificate(sha256: String) async {
        pendingUntrustedCert = nil
        if update("TRUST_RELAY_CERT", { $0.trustedRelayCertSHA256 = sha256 }) { await triggerSyncNow() }
    }

    func confirmPairing(invite: PairingInvite, peerName: String) async -> Bool {
        guard isUnlocked, payload.syncSession == nil else { return false }
        let current = generation
        if invite.relayURL != payload.relayEndpoint {
            guard update("PAIR_ENDPOINT", { data in
                data.relayEndpoint = invite.relayURL
                data.trustedRelayCertSHA256 = nil
            }) else { return false }
        }
        do {
            let (state, device) = try await relay.startPairing(
                relayURL: invite.relayURL, label: UIDevice.current.name,
                expectedApproverFP: invite.approverFingerprint, pinnedCertSHA256: payload.trustedRelayCertSHA256)
            guard current == generation, payload.relayEndpoint == invite.relayURL else { return false }
            var pairing = state
            pairing.peerName = peerName.trimmingCharacters(in: .whitespacesAndNewlines)
            return update("PAIR_START") { data in
                data.activePairing = pairing
                data.devices = [device]
            }
        } catch {
            if current == generation { relayFailure(error) }
            return false
        }
    }

    func pollActivePairing() async -> PairingClaimResult? {
        guard let pairing = payload.activePairing, !isClaiming else { return nil }
        isClaiming = true
        defer { isClaiming = false }
        do {
            let result = try await relay.claimPairing(state: pairing, pinnedCertSHA256: payload.trustedRelayCertSHA256)
            guard payload.activePairing == pairing else { return nil }
            switch result {
            case .pending: break
            case .approved(let session):
                guard update("PAIR_APPROVED", { data in
                    data.syncSession = session
                    data.activePairing = nil
                    data.journal = SyncJournal()
                    data.journal.dirty = Set(data.entries.map(\.id) + data.categories.filter { !$0.deleted }.map(\.id))
                }) else { return nil }
            case .rejected, .expired, .cancelled:
                update("PAIR_CLOSED") { $0.activePairing = nil }
                showToast("配对已拒绝、取消或过期")
            }
            return result
        } catch {
            if payload.activePairing == pairing { relayFailure(error) }
            return nil
        }
    }

    func cancelActivePairing() async {
        guard let pairing = payload.activePairing else { return }
        do {
            try await relay.cancelPairing(pairing, pin: payload.trustedRelayCertSHA256)
        } catch RelayAPIError.serverError(410, _) {
            // 服务端已过期，本地无需继续轮询。
        } catch {
            relayFailure(error)
            return
        }
        if payload.activePairing == pairing { update("PAIR_CANCEL") { $0.activePairing = nil } }
    }

    func revokeDevice(_ device: SyncDevice) async {
        guard let session = payload.syncSession, !device.isCurrentDevice else { return }
        do {
            let raw = try await relay.request(endpoint: payload.relayEndpoint, path: "/devices/\(device.id.uuidString.lowercased())",
                method: "DELETE", session: session, body: ["op": UUID().uuidString.lowercased()],
                pinnedCertSHA256: payload.trustedRelayCertSHA256)
            struct Receipt: Decodable { let revoked: Bool }
            guard try JSONDecoder().decode(Receipt.self, from: raw).revoked else { throw VaultError("中继未确认撤销") }
            guard session.deviceId == payload.syncSession?.deviceId else { return }
            if update("REVOKE_DEVICE", { $0.devices.removeAll { $0.id == device.id } }) {
                pendingApprovals.removeAll { $0.device.id == device.id }
                remoteGrants.removeAll { $0.device.id == device.id }
                showToast("中继已撤销设备")
            }
        } catch { relayFailure(error) }
    }

    func triggerSyncNow(automatic: Bool = false) async {
        guard !isSyncingNow, isUnlocked, !payload.relayEndpoint.isEmpty else { return }
        isSyncingNow = true
        defer { isSyncingNow = false }
        let endpoint = payload.relayEndpoint
        let pin = payload.trustedRelayCertSHA256
        let current = generation
        if payload.activePairing != nil { _ = await pollActivePairing(); return }
        do {
            guard let session = payload.syncSession else {
                let health = try await relay.request(endpoint: endpoint, path: "/health", pinnedCertSHA256: pin)
                guard current == generation, endpoint == payload.relayEndpoint else { return }
                let json = try JSONSerialization.jsonObject(with: health) as? [String: Any]
                guard json?["ready"] as? Bool == true, json?["protocol"] as? Int == 1 else { throw VaultError("中继协议不匹配或未就绪") }
                relayReachable = true
                relayStatusDetail = "中继可达，请扫码或输入接入码完成配对"
                return
            }
            let key = session.vaultKey

            // 在途密文必须先重放。用后续拉取的记录识别冲突，游标和对应变更在同一次写入中提交。
            while true {
                var next = payload
                let replaying = next.journal.inflight != nil
                guard let change = try next.prepareUpload(vault: session.vaultId, key: key) else { break }
                if !replaying { try save(next) }
                do {
                    let version = try await relay.pushChange(change, endpoint: endpoint, session: session, pin: pin)
                    guard current == generation, payload.journal.inflight == change else { return }
                    next = payload
                    next.journal.versions[change.id] = version
                } catch RelayAPIError.stale(let remote) {
                    guard current == generation, payload.journal.inflight == change else { return }
                    guard remote.id == change.id, remote.version > change.base else { throw VaultError("中继记录版本回退或标识不匹配，请重新配对") }
                    next = payload
                    next.journal.dirty.insert(change.id)
                    try next.receive(remote, vault: session.vaultId, key: key)
                }
                next.journal.inflight = nil
                try save(next)
            }
            let (changes, cursor) = try await relay.fetchChanges(endpoint: endpoint, session: session, pin: pin)
            guard current == generation, payload.syncSession?.deviceId == session.deviceId else { return }
            if cursor != session.cursor {
                var next = payload
                for change in changes { try next.receive(change, vault: session.vaultId, key: key) }
                next.syncSession?.cursor = cursor
                try save(next, action: "SYNC_RELAY")
            }
            let data = try await relay.request(endpoint: endpoint, path: "/devices", session: session, pinnedCertSHA256: pin)
            guard current == generation, payload.syncSession?.deviceId == session.deviceId else { return }
            let devices = try JSONDecoder().decode([RelayDeviceInfo].self, from: data)
            let linked = try devices.filter { !$0.revoked }.map { device in
                let signingKey = device.sign_pk.flatMap(RelaySyncService.decodeBase64URLNoPad)
                let boxKey = device.box_pk.flatMap(RelaySyncService.decodeBase64URLNoPad)
                if device.sign_pk != nil || device.box_pk != nil {
                    guard let signingKey, let boxKey,
                          RelaySyncService.computeDeviceFingerprint(signPublicKey: signingKey, boxPublicKey: boxKey) == device.fingerprint
                    else { throw VaultError("设备列表公钥指纹不一致") }
                }
                let own = device.id.uuidString.lowercased() == session.deviceId
                let name = device.fingerprint == session.approverFingerprint ? session.peerName ?? device.label : device.label
                return SyncDevice(id: device.id, name: name, role: own ? "本机" : "已授权终端", fingerprint: device.fingerprint,
                    lastSeenLabel: own ? "本机在线" : "中继已授权", isCurrentDevice: own, signingPublicKey: signingKey, boxPublicKey: boxKey)
            }
            if linked != payload.devices {
                var next = payload
                next.devices = linked
                try save(next)
            }
            relayReachable = true
            relayStatusDetail = nil
            if !automatic { showToast(payload.journal.conflicts.isEmpty ? "同步完成" : "有待处理的同步冲突") }
        } catch {
            if generation == current, endpoint == payload.relayEndpoint { relayFailure(error) }
        }
    }
}
