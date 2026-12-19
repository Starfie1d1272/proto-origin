import CryptoKit
import Foundation

/// RFC 6238 TOTP 生成器（支持标准 Base32 密钥与 otpauth:// URI）
enum TOTPGenerator {
    struct CodeResult: Equatable {
        let code: String
        let formatted: String
        let remainingSeconds: Int
        let period: Int
    }

    static func generate(secretInput: String, now: Date = Date(), period: Int = 30, digits: Int = 6) -> CodeResult? {
        var rawSecret = secretInput.trimmingCharacters(in: .whitespacesAndNewlines)
        var digits = digits
        var period = period
        var algorithm = "SHA1"
        if rawSecret.lowercased().hasPrefix("otpauth://") {
            guard let url = URLComponents(string: rawSecret), url.host?.lowercased() == "totp",
                  let params = url.queryItems else { return nil }
            for param in params {
                guard let value = param.value else { return nil }
                switch param.name.lowercased() {
                case "secret": rawSecret = value
                case "digits":
                    guard let n = Int(value) else { return nil }
                    digits = n
                case "period":
                    guard let n = Int(value) else { return nil }
                    period = n
                case "algorithm": algorithm = value.uppercased()
                default: break
                }
            }
        }
        guard period > 0, [6, 8].contains(digits), now.timeIntervalSince1970 >= 0 else { return nil }
        guard let keyData = decodeBase32(rawSecret), !keyData.isEmpty else {
            return nil
        }

        let elapsed = Int(now.timeIntervalSince1970)
        let counter = UInt64(elapsed / period)
        let remaining = period - (elapsed % period)

        var bigEndianCounter = counter.bigEndian
        let counterData = Data(bytes: &bigEndianCounter, count: MemoryLayout<UInt64>.size)

        let key = SymmetricKey(data: keyData)
        let digest: [UInt8]
        switch algorithm {
        case "SHA1": digest = Array(HMAC<Insecure.SHA1>.authenticationCode(for: counterData, using: key))
        case "SHA256": digest = Array(HMAC<SHA256>.authenticationCode(for: counterData, using: key))
        case "SHA512": digest = Array(HMAC<SHA512>.authenticationCode(for: counterData, using: key))
        default: return nil
        }
        let offset = Int(digest[digest.count - 1] & 0x0F)
        let truncated =
            (UInt32(digest[offset] & 0x7F) << 24) |
            (UInt32(digest[offset + 1]) << 16) |
            (UInt32(digest[offset + 2]) << 8) |
            UInt32(digest[offset + 3])

        let modulo: UInt32 = digits == 6 ? 1_000_000 : 100_000_000
        let otp = truncated % modulo
        let code = String(format: "%0\(digits)u", otp)
        let formatted = digits == 6 ? "\(code.prefix(3)) \(code.suffix(3))" : code

        return CodeResult(code: code, formatted: formatted, remainingSeconds: remaining, period: period)
    }

    static func decodeBase32(_ input: String) -> Data? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        let map = Dictionary(uniqueKeysWithValues: alphabet.enumerated().map { ($0.element, UInt8($0.offset)) })
        let cleaned = input
            .uppercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "=", with: "")

        guard !cleaned.isEmpty else { return nil }

        var buffer: UInt32 = 0
        var bitsLeft = 0
        var output = Data()

        for ch in cleaned {
            guard let val = map[ch] else { return nil }
            buffer = (buffer << 5) | UInt32(val)
            bitsLeft += 5
            if bitsLeft >= 8 {
                bitsLeft -= 8
                output.append(UInt8((buffer >> bitsLeft) & 0xFF))
            }
        }
        return output
    }
}
