import CryptoKit
import Foundation

enum PairingInviteError: LocalizedError, Equatable {
    case invalidPrefix
    case corruptedPayload
    case unsupportedVersion
    case invalidRelayURL
    case invalidFingerprint

    var errorDescription: String? {
        switch self {
        case .invalidPrefix: return "接入码格式无效，需以 po1: 开头"
        case .corruptedPayload: return "接入码内容损坏，请重新扫码或复制"
        case .unsupportedVersion: return "不支持的接入码版本，请升级客户端"
        case .invalidRelayURL: return "中继服务器地址无效（需为有效的 HTTPS 地址）"
        case .invalidFingerprint: return "公钥指纹无效，需为完整的 64 位十六进制"
        }
    }
}

enum RelayAPIError: LocalizedError {
    case untrustedCertificate(host: String, sha256: String)
    case stale(RelayRemoteRecord)
    case serverError(status: Int, code: String)
    case invalidResponse(String)
    case pairingDeliveryInvalid(String)

    var errorDescription: String? {
        switch self {
        case .untrustedCertificate:
            return "检测到局域网自签名证书，请先信任并钉扎证书"
        case .stale: return "记录已在其他设备上修改"
        case .serverError(let status, let code):
            switch code {
            case "NOT_BOUND": return "中继尚未绑定任何协议库，请先在桌面端绑定"
            case "PAIRING_EXPIRED": return "配对请求已过期，请重新扫码配对"
            case "PAIRING_CANCELLED": return "配对请求已被取消"
            case "PAIRING_NOT_FOUND": return "未找到对应的配对请求"
            case "DEVICE_REVOKED": return "该设备同步权限已被撤销"
            case "AUTH_INVALID": return "设备认证失败，请重新配对"
            case "CURSOR_INVALID": return "中继代次已变化，请断开并重新配对"
            default: return "中继错误 (\(status)): \(code)"
            }
        case .invalidResponse(let msg), .pairingDeliveryInvalid(let msg):
            return msg
        }
    }
}

struct PairingInvite: Equatable {
    let relayURL: String
    let approverFingerprint: String
    let peerName: String?
}

enum PairingClaimResult {
    case pending
    case rejected
    case expired
    case cancelled
    case approved(SyncSession)
}

struct RelayRemoteRecord: Codable {
    let id: String
    let version: Int
    let body: String
    let source: String?
}

struct RelayDeviceInfo: Decodable {
    let id: UUID
    let label: String
    let fingerprint: String
    let revoked: Bool
    let sign_pk: String?
    let box_pk: String?
}

private final class RelayPinningSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let pinnedSHA256: String?
    var capturedUntrustedCert: (host: String, sha256: String)?

    init(pinnedSHA256: String?) {
        self.pinnedSHA256 = pinnedSHA256?.lowercased()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        var cfError: CFError?
        if pinnedSHA256 == nil && SecTrustEvaluateWithError(trust, &cfError) {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }

        let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate]
        if let leaf = chain?.first {
            let der = SecCertificateCopyData(leaf) as Data
            let sha256 = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
            if let pinnedSHA256, !pinnedSHA256.isEmpty, sha256 == pinnedSHA256 {
                completionHandler(.useCredential, URLCredential(trust: trust))
                return
            }
            if pinnedSHA256 == nil { capturedUntrustedCert = (challenge.protectionSpace.host, sha256) }
        }

        completionHandler(.cancelAuthenticationChallenge, nil)
    }
}

/// 个人加密中继同步 & 跨端配对客户端（对齐 relay/server.py & src-tauri/src/sync.rs）
final class RelaySyncService {
    // MARK: - Pairing Handshake (/v1/pairings & /v1/pairings/{id}/claim)

    func startPairing(
        relayURL: String,
        label: String,
        expectedApproverFP: String,
        pinnedCertSHA256: String?
    ) async throws -> (ActivePairingState, SyncDevice) {
        let id = UUID()
        let deviceId = id.uuidString.lowercased()
        let signKey = Curve25519.Signing.PrivateKey()
        let boxKey = Curve25519.KeyAgreement.PrivateKey()
        let startOp = UUID().uuidString.lowercased()
        let claimOp = UUID().uuidString.lowercased()

        let signPkB64 = Self.encodeBase64URLNoPad(signKey.publicKey.rawRepresentation)
        let boxPkB64 = Self.encodeBase64URLNoPad(boxKey.publicKey.rawRepresentation)
        let proofMsg = "protoorigin-pair-v1\nstart\n\(deviceId)\n\(startOp)\n\(boxPkB64)"
        let proofSig = Self.encodeBase64URLNoPad(try signKey.signature(for: Data(proofMsg.utf8)))

        let body: [String: Any] = [
            "op": startOp,
            "id": deviceId,
            "label": label,
            "sign_pk": signPkB64,
            "box_pk": boxPkB64,
            "proof": proofSig
        ]

        let raw = try await request(
            endpoint: relayURL,
            path: "/pairings",
            method: "POST",
            body: body,
            pinnedCertSHA256: pinnedCertSHA256
        )

        guard let json = try JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let returnedId = json["id"] as? String, returnedId == deviceId,
              let epoch = json["epoch"] as? String,
              let vaultId = json["vault"] as? String,
              let expiresAt = json["expires_at"] as? Int64 else {
            throw RelayAPIError.invalidResponse("中继配对响应缺少必要字段")
        }

        let pairing = ActivePairingState(
            deviceId: deviceId,
            signingKey: signKey.rawRepresentation,
            boxKey: boxKey.rawRepresentation,
            startOp: startOp,
            claimOp: claimOp,
            relayURL: relayURL,
            epoch: epoch,
            vaultId: vaultId,
            expiresAt: expiresAt,
            expectedApproverFP: expectedApproverFP,
            peerName: ""
        )
        let fingerprint = Self.computeDeviceFingerprint(signPublicKey: signKey.publicKey.rawRepresentation,
                                                        boxPublicKey: boxKey.publicKey.rawRepresentation)
        let device = SyncDevice(id: id, name: label, role: "本机", fingerprint: fingerprint,
                                lastSeenLabel: "等待批准", isCurrentDevice: true)
        return (pairing, device)
    }

    func claimPairing(state: ActivePairingState, pinnedCertSHA256: String?) async throws -> PairingClaimResult {
        let signKey = try Curve25519.Signing.PrivateKey(rawRepresentation: state.signingKey)
        let boxKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: state.boxKey)

        let claimMsg = "protoorigin-pair-v1\nclaim\n\(state.deviceId)\n\(state.claimOp)"
        let claimSig = Self.encodeBase64URLNoPad(try signKey.signature(for: Data(claimMsg.utf8)))

        let raw: Data
        do {
            raw = try await request(endpoint: state.relayURL, path: "/pairings/\(state.deviceId)/claim",
                                    method: "POST", body: ["op": state.claimOp, "proof": claimSig], pinnedCertSHA256: pinnedCertSHA256)
        } catch RelayAPIError.serverError(_, "PAIRING_EXPIRED") { return .expired }
          catch RelayAPIError.serverError(_, "PAIRING_CANCELLED") { return .cancelled }
        guard let json = try JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let pStatus = json["status"] as? String else { throw RelayAPIError.invalidResponse("配对响应无效") }
        if pStatus == "pending" { return .pending }
        if pStatus == "rejected" { return .rejected }
        guard pStatus == "approved" else {
            throw RelayAPIError.invalidResponse("配对状态无效: \(pStatus)")
        }

        // 严格校验桌面端签名交付包 (verify_delivery_packet)
        guard let approverSignB64 = json["approver_sign_pk"] as? String,
              let approverBoxB64 = json["approver_box_pk"] as? String,
              let packetB64 = json["packet"] as? String,
              let sigB64 = json["signature"] as? String,
              let approverSignData = Self.decodeBase64URLNoPad(approverSignB64),
              let approverBoxData = Self.decodeBase64URLNoPad(approverBoxB64),
              let packetRaw = Self.decodeBase64URLNoPad(packetB64),
              let sigData = Self.decodeBase64URLNoPad(sigB64) else {
            throw RelayAPIError.pairingDeliveryInvalid("配对交付载荷字段不完整")
        }

        let actualFP = Self.computeDeviceFingerprint(signPublicKey: approverSignData, boxPublicKey: approverBoxData)
        guard actualFP == state.expectedApproverFP else {
            throw RelayAPIError.pairingDeliveryInvalid("授权端公钥指纹不匹配，已拦截")
        }

        let approverVerifyingKey = try Curve25519.Signing.PublicKey(rawRepresentation: approverSignData)
        let signedPayload = Data("protoorigin-delivery-v1\0".utf8) + packetRaw
        guard approverVerifyingKey.isValidSignature(sigData, for: signedPayload) else {
            throw RelayAPIError.pairingDeliveryInvalid("配对交付签名无效")
        }

        guard let packet = try? JSONSerialization.jsonObject(with: packetRaw) as? [String: Any],
              let pId = packet["id"] as? String, pId == state.deviceId,
              let pVault = packet["vault"] as? String, pVault == state.vaultId,
              let pEpoch = packet["epoch"] as? String, pEpoch == state.epoch,
              let pOrigin = packet["origin"] as? String, pOrigin == state.relayURL,
              let recSign = packet["recipient_sign_pk"] as? String,
              recSign == Self.encodeBase64URLNoPad(signKey.publicKey.rawRepresentation),
              let recBox = packet["recipient_box_pk"] as? String,
              recBox == Self.encodeBase64URLNoPad(boxKey.publicKey.rawRepresentation),
              let appSign = packet["approver_sign_pk"] as? String, appSign == approverSignB64,
              let appBox = packet["approver_box_pk"] as? String, appBox == approverBoxB64,
              let sealedB64 = packet["sealed"] as? String,
              let sealedData = Self.decodeBase64URLNoPad(sealedB64) else {
            throw RelayAPIError.pairingDeliveryInvalid("配对交付身份或中继不匹配")
        }

        // 用本机 X25519 私钥解封 crypto_box 密文，获取 Bearer Token 与共享 32 字节 Vault Key
        let plainDelivery = try ProtoOriginCrypto.unsealCryptoBox(sealed: sealedData, recipientPrivateKey: boxKey)
        struct Delivery: Decodable {
            struct Material: Decodable {
                let id: String
                let key: Data
                let recovery_wrap: VaultBackup.RecoveryWrap?
            }
            let device_id: String
            let token: String
            let material: Material
        }
        let delivery = try JSONDecoder().decode(Delivery.self, from: plainDelivery)
        guard delivery.device_id == state.deviceId, delivery.material.id == state.vaultId,
              delivery.material.key.count == 32, Self.decodeBase64URLNoPad(delivery.token)?.count == 32 else {
            throw RelayAPIError.pairingDeliveryInvalid("无法校验共享密钥材料")
        }
        let session = SyncSession(
            deviceId: state.deviceId, signingKey: state.signingKey, boxKey: state.boxKey,
            token: delivery.token, vaultId: state.vaultId, vaultKey: delivery.material.key, epoch: state.epoch,
            cursor: "", approverFingerprint: actualFP, peerName: state.peerName.isEmpty ? nil : state.peerName,
            recoveryWrap: delivery.material.recovery_wrap
        )
        return .approved(session)
    }

    func cancelPairing(_ pairing: ActivePairingState, pin: String?) async throws {
        let sign = try Curve25519.Signing.PrivateKey(rawRepresentation: pairing.signingKey)
        let op = UUID().uuidString.lowercased()
        let proof = try sign.signature(for: Data("protoorigin-pair-v1\ncancel\n\(pairing.deviceId)\n\(op)".utf8))
        _ = try await request(endpoint: pairing.relayURL, path: "/pairings/\(pairing.deviceId)", method: "DELETE",
                              body: ["op": op, "proof": Self.encodeBase64URLNoPad(proof)], pinnedCertSHA256: pin)
    }

    func fetchChanges(endpoint: String, session: SyncSession, pin: String?) async throws -> ([RelayRemoteRecord], String) {
        struct Page: Decodable {
            let changes: [RelayRemoteRecord]
            let cursor: String
            let more: Bool
            let high_water: Int
        }
        var cursor = session.cursor
        var changes: [RelayRemoteRecord] = []
        var high: Int?
        var canRestart = !cursor.isEmpty
        while true {
            var query = URLComponents()
            var params: [URLQueryItem] = []
            if !cursor.isEmpty { params.append(URLQueryItem(name: "cursor", value: cursor)) }
            if let high { params.append(URLQueryItem(name: "until", value: String(high))) }
            query.queryItems = params.isEmpty ? nil : params
            let data: Data
            do {
                data = try await request(endpoint: endpoint, path: "/changes" + (query.string ?? ""),
                                         session: session, pinnedCertSHA256: pin)
            } catch RelayAPIError.serverError(_, "CURSOR_INVALID") where canRestart {
                cursor = ""
                high = nil
                changes.removeAll()
                canRestart = false
                continue
            }
            let page = try JSONDecoder().decode(Page.self, from: data)
            guard page.cursor.hasPrefix("\(session.epoch):"), !page.more || page.cursor != cursor else {
                throw VaultError("中继游标异常或代次已变更，请断开并重新配对")
            }
            changes += page.changes
            if !page.more { return (changes, page.cursor) }
            cursor = page.cursor
            high = page.high_water
        }
    }

    func pushChange(_ change: PendingChange, endpoint: String, session: SyncSession, pin: String?) async throws -> Int {
        let data = try await request(endpoint: endpoint, path: "/changes", method: "POST", session: session,
            body: ["op": change.op, "vault": session.vaultId, "epoch": session.epoch, "id": change.id,
                   "base": change.base, "body": change.body], pinnedCertSHA256: pin)
        struct Receipt: Decodable { let version: Int }
        let result = try JSONDecoder().decode(Receipt.self, from: data)
        guard result.version == change.base + 1 else { throw VaultError("中继确认版本无效") }
        return result.version
    }

    func request(endpoint: String, path: String, method: String = "GET", session identity: SyncSession? = nil,
                 body: [String: Any]? = nil, pinnedCertSHA256: String?) async throws -> Data {
        guard let url = URL(string: "\(endpoint)/v1\(path)") else { throw PairingInviteError.invalidRelayURL }
        var req = URLRequest(url: url, timeoutInterval: 8.0)
        req.httpMethod = method
        if let identity {
            req.setValue("Bearer \(identity.token)", forHTTPHeaderField: "Authorization")
            req.setValue(identity.deviceId, forHTTPHeaderField: "X-Device-ID")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let delegate = RelayPinningSessionDelegate(pinnedSHA256: pinnedCertSHA256)
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw RelayAPIError.invalidResponse("未收到有效 HTTP 响应")
            }
            if (200...299).contains(http.statusCode) { return data }
            struct Failure: Decodable { let error: String; let remote: RelayRemoteRecord? }
            let failure = try JSONDecoder().decode(Failure.self, from: data)
            if failure.error == "STALE_BASE", let remote = failure.remote { throw RelayAPIError.stale(remote) }
            throw RelayAPIError.serverError(status: http.statusCode, code: failure.error)
        } catch let apiErr as RelayAPIError {
            throw apiErr
        } catch {
            if let cert = delegate.capturedUntrustedCert {
                throw RelayAPIError.untrustedCertificate(host: cert.host, sha256: cert.sha256)
            }
            throw RelayAPIError.invalidResponse(Self.describeNetworkError(error, url: url))
        }
    }

    private static func describeNetworkError(_ error: Error, url: URL) -> String {
        if let urlErr = error as? URLError {
            switch urlErr.code {
            case .timedOut:
                return "连接超时，请确认手机与中继在同一局域网"
            case .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet:
                return "无法连接 \(url.host ?? "中继"):\(url.port ?? 443)，请检查中继监听与本地网络权限"
            case .serverCertificateUntrusted, .secureConnectionFailed:
                return "TLS 证书校验失败：\(urlErr.localizedDescription)"
            default:
                return urlErr.localizedDescription
            }
        }
        return error.localizedDescription
    }

    // MARK: - Fingerprints & Invites

    /// 计算与桌面端完全一致的 64 位小写 hex 设备指纹：SHA256("protoorigin-device-v1\0" || sign_pk || box_pk)
    static func computeDeviceFingerprint(signPublicKey: Data, boxPublicKey: Data) -> String {
        var hasher = SHA256()
        hasher.update(data: Data("protoorigin-device-v1\0".utf8))
        hasher.update(data: signPublicKey)
        hasher.update(data: boxPublicKey)
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// 规范化公钥指纹：忽略空白、连字符与冒号并转小写，严格校验 64 位十六进制
    static func normalizeFingerprint(_ raw: String) throws -> String {
        let cleaned = raw
            .filter { !$0.isWhitespace && $0 != "-" && $0 != ":" }
            .lowercased()
        let isHex = cleaned.unicodeScalars.allSatisfy {
            (48...57).contains($0.value) || (97...102).contains($0.value)
        }
        guard cleaned.count == 64 && isHex else {
            throw PairingInviteError.invalidFingerprint
        }
        return cleaned
    }

    /// 解析 `po1:<base64>` 配对接入码（支持标准 Base64 与 Base64URL，兼容无 padding）
    static func parseInvite(_ raw: String) throws -> PairingInvite {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let jsonData: Data
        if trimmed.hasPrefix("{") {
            jsonData = Data(trimmed.utf8)
        } else if trimmed.hasPrefix("po1:") {
            let encoded = String(trimmed.dropFirst(4))
            guard let decoded = decodeBase64Flexible(encoded) else {
                throw PairingInviteError.corruptedPayload
            }
            jsonData = decoded
        } else {
            throw PairingInviteError.invalidPrefix
        }

        guard let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw PairingInviteError.corruptedPayload
        }
        guard let v = obj["v"] as? Int, v == 1 else {
            throw PairingInviteError.unsupportedVersion
        }
        guard let rawURL = obj["u"] as? String,
              let normalizedURL = normalizeRelayURL(rawURL) else {
            throw PairingInviteError.invalidRelayURL
        }
        guard let rawFP = obj["f"] as? String else {
            throw PairingInviteError.invalidFingerprint
        }
        let fp = try normalizeFingerprint(rawFP)
        let peerName = (obj["n"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return PairingInvite(
            relayURL: normalizedURL,
            approverFingerprint: fp,
            peerName: (peerName?.isEmpty == false) ? peerName : nil
        )
    }

    /// 生成 `po1:<base64>` 配对接入码（不含任何私钥材料）
    static func makeInvite(relayURL: String, fingerprint: String) throws -> String {
        guard let normalizedURL = normalizeRelayURL(relayURL) else {
            throw PairingInviteError.invalidRelayURL
        }
        let fp = try normalizeFingerprint(fingerprint)
        let payload: [String: Any] = [
            "v": 1,
            "u": normalizedURL,
            "f": fp
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return "po1:\(encodeBase64URLNoPad(data))"
    }

    /// 将 64 位指纹按 4 字符分组（每行 4 组，共 4 行）便于双屏逐段核对
    static func formatFingerprintBlocks(_ hex64: String) -> String {
        let clean = hex64.filter { !$0.isWhitespace && $0 != "·" && $0 != "-" && $0 != ":" }.uppercased()
        var blocks: [String] = []
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 4, limitedBy: clean.endIndex) ?? clean.endIndex
            blocks.append(String(clean[idx..<next]))
            idx = next
        }
        var lines: [String] = []
        for i in stride(from: 0, to: blocks.count, by: 4) {
            let end = min(i + 4, blocks.count)
            lines.append(blocks[i..<end].joined(separator: " "))
        }
        return lines.joined(separator: "\n")
    }

    /// 列表行紧凑指纹预览（如 `A4F9 · 82C1 · … · 09E7`）
    static func compactFingerprint(_ hex64: String) -> String {
        let clean = hex64.filter { !$0.isWhitespace && $0 != "·" && $0 != "-" && $0 != ":" }.uppercased()
        guard clean.count >= 16 else { return clean }
        return "\(clean.prefix(4)) · \(clean.dropFirst(4).prefix(4)) · … · \(clean.suffix(4))"
    }

    static func normalizeRelayURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var url = URLComponents(string: trimmed), url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else { return nil }
        url.scheme = "https"
        url.host = host.lowercased()
        if url.port == 443 { url.port = nil }
        while url.path.hasSuffix("/") { url.path.removeLast() }
        return url.string
    }

    /// 按中继协议（URL_SAFE_NO_PAD）编码二进制字段，不输出 `+`、`/` 与 `=`
    static func encodeBase64URLNoPad(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// 严格按中继协议（URL_SAFE_NO_PAD）解码并校验规范回环，拒绝标准 Base64 字符或 `=` 填充
    static func decodeBase64URLNoPad(_ raw: String) -> Data? {
        guard !raw.isEmpty,
              raw.unicodeScalars.allSatisfy({
                  (65...90).contains($0.value) ||
                  (97...122).contains($0.value) ||
                  (48...57).contains($0.value) ||
                  $0.value == 45 || // '-'
                  $0.value == 95    // '_'
              }) else {
            return nil
        }
        var standard = raw
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = standard.count % 4
        if rem > 0 {
            standard += String(repeating: "=", count: 4 - rem)
        }
        guard let decoded = Data(base64Encoded: standard),
              encodeBase64URLNoPad(decoded) == raw else {
            return nil
        }
        return decoded
    }

    private static func decodeBase64Flexible(_ raw: String) -> Data? {
        var s = raw
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rem = s.count % 4
        if rem > 0 {
            s += String(repeating: "=", count: 4 - rem)
        }
        return Data(base64Encoded: s)
    }
}
