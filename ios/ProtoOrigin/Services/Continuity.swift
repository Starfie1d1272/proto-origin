import CryptoKit
import Foundation

struct DemandApproval: Decodable {
    let client: String
    let tool: String
    let summary: String
    let max_minutes: Int
    let scopes: [String]
    let cooldown: Int

    func decision(approved: Bool, minutes: Int, scope: String, denialSeconds: Int?) throws -> [String: Any] {
        let seconds = denialSeconds ?? cooldown
        guard minutes >= 0, minutes <= max_minutes, minutes == 0 || scopes.contains(scope),
              seconds >= cooldown, seconds <= 3600 else { throw VaultError("授权范围已失效") }
        return ["kind": "approval_decision", "approved": approved, "minutes": minutes,
                "scope": minutes == 0 ? "once" : scope, "cooldown": seconds]
    }
}

struct PendingApproval: Identifiable {
    let id: String
    let device: SyncDevice
    let summary: String
    let expires: Int64
    var demand: DemandApproval?
    var sourceDevice: String { device.name }
}

struct RemoteGrant: Identifiable {
    let id: String
    let device: SyncDevice
    let summary: String
    let expires: Int64?
    let paused: Bool
}

struct DeviceSignal: Decodable {
    let id: String
    let sender: String
    let recipient: String
    let expires: Int64
    let thread: String
    let epoch: String
    let body: String
    let signature: String

    func open(session: SyncSession, peer: SyncDevice) throws -> Data {
        let signed = "protoorigin-signal-v1\n\(epoch)\n\(sender)\n\(recipient)\n\(id)\n\(thread)\n\(expires)\n\(body)"
        guard epoch == session.epoch, recipient == session.deviceId, sender == peer.id.uuidString.lowercased(),
              thread.isEmpty, UUID(uuidString: id) != nil, expires > Int64(Date().timeIntervalSince1970),
              let sign = peer.signingPublicKey,
              let sig = RelaySyncService.decodeBase64URLNoPad(signature),
              try Curve25519.Signing.PublicKey(rawRepresentation: sign).isValidSignature(sig, for: Data(signed.utf8)),
              let sealed = RelaySyncService.decodeBase64URLNoPad(body) else { throw VaultError("联动消息已过期或签名无效") }
        return try ProtoOriginCrypto.unsealCryptoBox(sealed: sealed, recipientPrivateKey: .init(rawRepresentation: session.boxKey))
    }
}

extension VaultViewModel {
    // 只向扫码时已核对的授权端投递。设备列表中的名称和服务器声称的指纹不构成信任。
    var linkedDesktop: SyncDevice? {
        guard let fp = payload.syncSession?.approverFingerprint else { return nil }
        return payload.devices.first { !$0.isCurrentDevice && $0.fingerprint == fp && $0.boxPublicKey != nil }
    }

    private func sendSignal(_ message: [String: Any], to device: SyncDevice, thread: String = "") async throws {
        guard let session = payload.syncSession, linkedDesktop == device,
              let key = device.boxPublicKey else { throw VaultError("授权设备不在线或未配对") }
        let sealed = try ProtoOriginCrypto.sealCryptoBox(JSONSerialization.data(withJSONObject: message),
                                                        recipient: .init(rawRepresentation: key))
        let body = RelaySyncService.encodeBase64URLNoPad(sealed)
        let id = UUID().uuidString.lowercased()
        let expires = Int64(Date().timeIntervalSince1970) + 30
        let recipient = device.id.uuidString.lowercased()
        let signed = "protoorigin-signal-v1\n\(session.epoch)\n\(session.deviceId)\n\(recipient)\n\(id)\n\(thread)\n\(expires)\n\(body)"
        let signature = try Curve25519.Signing.PrivateKey(rawRepresentation: session.signingKey).signature(for: Data(signed.utf8))
        let raw = try await relay.request(endpoint: payload.relayEndpoint, path: "/signals", method: "POST", session: session,
            body: ["id": id, "recipient": recipient, "expires": expires, "thread": thread,
                   "body": body, "signature": RelaySyncService.encodeBase64URLNoPad(signature)],
            pinnedCertSHA256: payload.trustedRelayCertSHA256)
        struct Receipt: Decodable { let id: String }
        guard try JSONDecoder().decode(Receipt.self, from: raw).id == id else { throw VaultError("中继未确认接收") }
    }

    func push(_ value: String, to device: SyncDevice) async {
        guard payload.pushContinuityEnabled else { return }
        do {
            try await sendSignal(["kind": "clipboard", "value": value], to: device)
            if isUnlocked { showToast("已发送密文，桌面端需在 30 秒内接收") }
        } catch { showToast(error.localizedDescription) }
    }

    func resolveApproval(_ request: PendingApproval, approved: Bool, minutes: Int = 0, scope: String = "once", cooldown: Int? = nil) async {
        let current = generation
        do {
            if approved { _ = try await bioAuth.evaluateFaceID(reason: "批准桌面端 MCP 授权") }
            guard current == generation, payload.remoteApprovalEnabled,
                  pendingApprovals.contains(where: { $0.id == request.id }),
                  request.expires > Int64(Date().timeIntervalSince1970) else { throw VaultError("审批请求已失效") }
            var reply: [String: Any] = ["kind": "decision", "approved": approved]
            if let demand = request.demand {
                reply = try demand.decision(approved: approved, minutes: minutes, scope: scope, denialSeconds: cooldown)
            }
            try await sendSignal(reply, to: request.device, thread: request.id)
            pendingApprovals.removeAll { $0.id == request.id }
            showToast("已向桌面端发送审批结果")
        } catch { if current == generation { showToast(error.localizedDescription) } }
    }

    enum GrantAction: String { case revoke, pause, resume }

    func manageGrant(_ grant: RemoteGrant, action: GrantAction) async {
        let current = generation
        do {
            if action == .resume { _ = try await bioAuth.evaluateFaceID(reason: "恢复桌面端 MCP 授权") }
            guard current == generation, payload.remoteApprovalEnabled else { return }
            try await sendSignal(["kind": action.rawValue, "id": grant.id], to: grant.device)
            showToast("请求已发送，等待桌面端确认")
        } catch { if current == generation { showToast(error.localizedDescription) } }
    }

    func receiveSignals(refresh: Bool) async {
        guard let session = payload.syncSession, let peer = linkedDesktop, payload.remoteApprovalEnabled else { return }
        let current = generation
        let now = Int64(Date().timeIntervalSince1970)
        pendingApprovals.removeAll { $0.expires <= now }
        remoteGrants.removeAll { ($0.expires ?? .max) <= now }
        do {
            if refresh { try await sendSignal(["kind": "list", "on_demand": 1], to: peer) }
            let raw = try await relay.request(endpoint: payload.relayEndpoint, path: "/signals/receive", method: "POST",
                                              session: session, body: [:], pinnedCertSHA256: payload.trustedRelayCertSHA256)
            guard current == generation, payload.remoteApprovalEnabled, linkedDesktop == peer else { return }
            struct Message: Decodable {
                struct Grant: Decodable {
                    let id: String
                    let expires_at: Int64?
                    let label: String?
                    let status: String
                }
                let kind: String
                let id: String?
                let request: DemandApproval?
                let summary: String?
                let grants: [Grant]?
            }
            for signal in try JSONDecoder().decode([DeviceSignal].self, from: raw) {
                let clear = try signal.open(session: session, peer: peer)
                let message = try JSONDecoder().decode(Message.self, from: clear)
                switch message.kind {
                case "approval_request":
                    guard let request = message.request, !request.scopes.isEmpty, (0...60).contains(request.max_minutes)
                    else { throw VaultError("缺少按需授权范围") }
                    pendingApprovals.append(PendingApproval(id: signal.id, device: peer,
                        summary: request.summary, expires: signal.expires, demand: request))
                    showToast("设备与联动中有待审批的 MCP 请求")
                case "approval_closed":
                    pendingApprovals.removeAll { $0.id == message.id && $0.device == peer }
                case "approval":
                    guard let summary = message.summary else { throw VaultError("缺少审批范围") }
                    pendingApprovals.append(PendingApproval(id: signal.id, device: peer, summary: summary, expires: signal.expires))
                    showToast("设备与联动中有待审批的 MCP 请求")
                case "grants":
                    guard let grants = message.grants else { throw VaultError("授权列表不完整") }
                    remoteGrants = grants.map { grant in
                        let time = grant.expires_at.map { Date(timeIntervalSince1970: TimeInterval($0)).formatted() } ?? "无限期"
                        return RemoteGrant(id: grant.id, device: peer,
                            summary: "\(grant.label ?? "MCP") · \(grant.id.prefix(8)) · \(time)", expires: grant.expires_at, paused: grant.status == "paused")
                    }
                case "copied": showToast("桌面已复制，30 秒后自动清除")
                default: throw VaultError("无法识别联动消息")
                }
            }
        } catch {
            if current == generation { relayStatusDetail = error.localizedDescription }
        }
    }
}
