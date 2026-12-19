import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// 每个本机库独立托管包装密钥，系统录入的生物信息变化后原项无法读取。
struct BiometricAuthService {
    let vaultID: String

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.protoorigin.ios.biometry",
            kSecAttrAccount as String: vaultID
        ]
    }

    func evaluateFaceID(reason: String) async throws -> LAContext {
        let context = LAContext()
        context.localizedFallbackTitle = ""
        guard try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
        else { throw VaultError("生物识别未通过") }
        return context
    }

    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw VaultError("无法移除本机生物认证凭据（\(status)）")
        }
    }

    func enroll() throws -> SymmetricKey {
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                          .biometryCurrentSet, nil) else { throw VaultError("无法启用生物识别") }
        let key = SymmetricKey(size: .bits256)
        var item = query
        item[kSecAttrAccessControl as String] = access
        item[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        try remove()
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw VaultError("无法保存生物识别凭据（\(status)）") }
        return key
    }

    func unlock(using context: LAContext) throws -> SymmetricKey {
        var item = query
        item[kSecUseAuthenticationContext as String] = context
        item[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            throw VaultError("生物识别凭据已失效，请使用主密码解锁并重新启用")
        }
        return SymmetricKey(data: data)
    }
}
