import CommonCrypto
import Foundation
import Security

/// Holds the app's secret config (the URLs). They exist in the app ONLY as an
/// encrypted blob. The decryption key is derived from the password (PBKDF2) and is
/// never stored in the binary. Without the correct password the key cannot be
/// formed, so the URLs cannot be decrypted — removing or patching the password
/// check does not open the app, because there is simply nothing to load.
///
/// The password itself is never stored, not even as a hash: a password is "correct"
/// only when it decrypts the blob and the HMAC verifies.
final class Vault {
    static let shared = Vault()
    private init() {}

    // base64( salt(16) | iv(16) | AES-256-CBC(ciphertext) | HMAC-SHA256(32) )
    // Produced off-device from the password + URLs. No plaintext URL is in the app.
    private static let blob =
        "QXxApVld1vuHw3ZdDNpjCvaSnjNu+Cbj7P5TYZ7gVDjdDpxlCoTUWOUamV4aGIWPXXEkjA6d0qxEYEqkUNCDtBNJoD4ejc3jMTEZSHlb/5i7yt3Zsb6zoTXRSwbBa1MqLLWm0OD+wERM+zugPwMVBeTKgJhsMlRPBnkEn1lBXuFryuvOuH3tG7kVL+9z0LHkiyq2jdEXRJFR5s8uByZ8Ig=="
    private static let iterations = 150_000
    private static let keychainAccount = "mono.vault.key.v1"

    /// Decrypted URLs — available only after a successful unlock, empty otherwise.
    private(set) var urls: [String] = []
    var isUnlocked: Bool { !urls.isEmpty }

    /// Try a password: derive the key, verify + decrypt. On success keep the URLs,
    /// store the key in the Keychain so we don't ask again, and return true.
    @discardableResult
    func unlock(password: String) -> Bool {
        guard let raw = Data(base64Encoded: Self.blob), raw.count > 64 else { return false }
        let salt = raw.prefix(16)
        let key = Self.pbkdf2(password: password, salt: Data(salt), length: 64)
        guard key.count == 64, let list = decrypt(raw: raw, derivedKey: key) else { return false }
        urls = list
        saveKey(key)
        return true
    }

    /// On launch: if the key was saved before, decrypt without asking for the password.
    @discardableResult
    func tryAutoUnlock() -> Bool {
        guard let key = loadKey(),
              let raw = Data(base64Encoded: Self.blob),
              let list = decrypt(raw: raw, derivedKey: key) else { return false }
        urls = list
        return true
    }

    func lock() {
        urls = []
        deleteKey()
    }

    // MARK: - Crypto

    /// raw = salt(16) | iv(16) | ciphertext | mac(32); derivedKey = encKey(32) | macKey(32).
    private func decrypt(raw: Data, derivedKey key: Data) -> [String]? {
        guard raw.count > 16 + 16 + 32, key.count == 64 else { return nil }
        let salt = raw.subdata(in: 0..<16)
        let iv = raw.subdata(in: 16..<32)
        let ct = raw.subdata(in: 32..<(raw.count - 32))
        let mac = raw.subdata(in: (raw.count - 32)..<raw.count)
        let encKey = key.subdata(in: 0..<32)
        let macKey = key.subdata(in: 32..<64)

        // HMAC-SHA256 over salt | iv | ciphertext, compared in constant time.
        var authed = Data(); authed.append(salt); authed.append(iv); authed.append(ct)
        guard Self.constantTimeEqual(Self.hmac(key: macKey, data: authed), mac) else { return nil }

        guard let plain = Self.aesCBCDecrypt(key: encKey, iv: iv, data: ct),
              let text = String(data: plain, encoding: .utf8) else { return nil }
        let list = text.split(separator: "\n").map(String.init)
        return list.isEmpty ? nil : list
    }

    private static func pbkdf2(password: String, salt: Data, length: Int) -> Data {
        let pw = Array(password.utf8)
        guard !pw.isEmpty else { return Data() }
        var out = Data(count: length)
        let status: Int32 = out.withUnsafeMutableBytes { outPtr in
            salt.withUnsafeBytes { saltPtr in
                pw.withUnsafeBytes { pwPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        pwPtr.baseAddress!.assumingMemoryBound(to: CChar.self), pw.count,
                        saltPtr.baseAddress!.assumingMemoryBound(to: UInt8.self), salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        outPtr.baseAddress!.assumingMemoryBound(to: UInt8.self), length)
                }
            }
        }
        return Int(status) == kCCSuccess ? out : Data()
    }

    private static func hmac(key: Data, data: Data) -> Data {
        var mac = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
        mac.withUnsafeMutableBytes { macPtr in
            key.withUnsafeBytes { kPtr in
                data.withUnsafeBytes { dPtr in
                    CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA256),
                           kPtr.baseAddress, key.count,
                           dPtr.baseAddress, data.count,
                           macPtr.baseAddress)
                }
            }
        }
        return mac
    }

    private static func aesCBCDecrypt(key: Data, iv: Data, data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        var out = Data(count: data.count + kCCBlockSizeAES128)
        var moved = 0
        let status: Int32 = out.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { dPtr in
                iv.withUnsafeBytes { ivPtr in
                    key.withUnsafeBytes { kPtr in
                        CCCrypt(CCOperation(kCCDecrypt),
                                CCAlgorithm(kCCAlgorithmAES),
                                CCOptions(kCCOptionPKCS7Padding),
                                kPtr.baseAddress, key.count,
                                ivPtr.baseAddress,
                                dPtr.baseAddress, data.count,
                                outPtr.baseAddress, outPtr.count,
                                &moved)
                    }
                }
            }
        }
        guard Int(status) == kCCSuccess else { return nil }
        return out.prefix(moved)
    }

    private static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
    }

    // MARK: - Keychain (stores the derived key so the password isn't asked again)

    private func saveKey(_ key: Data) {
        deleteKey()
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: Self.keychainAccount,
            kSecValueData as String: key,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        SecItemAdd(q as CFDictionary, nil)
    }

    private func loadKey() -> Data? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: Self.keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, data.count == 64 else { return nil }
        return data
    }

    private func deleteKey() {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: Self.keychainAccount,
        ]
        SecItemDelete(q as CFDictionary)
    }
}
