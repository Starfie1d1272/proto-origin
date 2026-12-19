import CryptoKit
import Foundation

struct PairingRequest: Identifiable {
    struct Raw: Decodable {
        let id, label, sign_pk, box_pk, epoch, vault: String
        let expires_at: Int64
    }

    let id: String
    let label: String
    let expires_at: Int64
    let fingerprint: String
    let boxKey: Curve25519.KeyAgreement.PublicKey
    let sign_pk: String
    let box_pk: String

    init(_ raw: Raw, session: SyncSession) throws {
        guard UUID(uuidString: raw.id) != nil, raw.vault == session.vaultId, raw.epoch == session.epoch,
              let sign = RelaySyncService.decodeBase64URLNoPad(raw.sign_pk), sign.count == 32,
              let box = RelaySyncService.decodeBase64URLNoPad(raw.box_pk) else {
            throw VaultError("配对申请的身份或公钥无效")
        }
        id = raw.id
        label = raw.label
        expires_at = raw.expires_at
        sign_pk = raw.sign_pk
        box_pk = raw.box_pk
        boxKey = try .init(rawRepresentation: box)
        fingerprint = RelaySyncService.computeDeviceFingerprint(signPublicKey: sign, boxPublicKey: box)
    }
}

extension RelaySyncService {
    func decide(_ peer: PairingRequest, fingerprint: String?, session: SyncSession, endpoint: String, pin: String?) async throws {
        var decision: [String: Any] = ["op": UUID().uuidString.lowercased(), "approve": fingerprint != nil]
        if let fingerprint {
            guard let recovery = session.recoveryWrap else { throw VaultError("无法读取授权端密钥") }
            let signer = try Curve25519.Signing.PrivateKey(rawRepresentation: session.signingKey)
            let boxKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: session.boxKey)
            let token = SymmetricKey(size: .bits256).withUnsafeBytes { Self.encodeBase64URLNoPad(Data($0)) }
            let material: [String: Any] = ["id": session.vaultId, "key": session.vaultKey.base64EncodedString(),
                                           "recovery_wrap": ["format": recovery.format, "body": recovery.body]]
            let clear = try JSONSerialization.data(withJSONObject: ["material": material, "device_id": peer.id, "token": token])
            let sealed = try ProtoOriginCrypto.sealCryptoBox(clear, recipient: peer.boxKey)
            // 签名覆盖双方公钥、中继来源和代次。中继只持有令牌摘要与收件人可解封的密文。
            let packet = try JSONSerialization.data(withJSONObject: [
                "id": peer.id, "vault": session.vaultId, "epoch": session.epoch, "origin": endpoint,
                "recipient_sign_pk": peer.sign_pk, "recipient_box_pk": peer.box_pk,
                "approver_sign_pk": Self.encodeBase64URLNoPad(signer.publicKey.rawRepresentation),
                "approver_box_pk": Self.encodeBase64URLNoPad(boxKey.publicKey.rawRepresentation),
                "sealed": Self.encodeBase64URLNoPad(sealed)
            ])
            let signature = try signer.signature(for: Data("protoorigin-delivery-v1\0".utf8) + packet)
            decision["fingerprint"] = fingerprint
            decision["packet"] = Self.encodeBase64URLNoPad(packet)
            decision["signature"] = Self.encodeBase64URLNoPad(signature)
            decision["verifier"] = SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        _ = try await request(endpoint: endpoint, path: "/pairings/\(peer.id)/decision", method: "POST",
                              session: session, body: decision, pinnedCertSHA256: pin)
    }
}
