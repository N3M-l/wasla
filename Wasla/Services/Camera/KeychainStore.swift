import Foundation
import Security

/// كلمات مرور الكاميرات المحفوظة في Keychain النظام فقط — لا قاعدة
/// بيانات ولا ملفات ولا سجلات. عند حذف الكاميرا المحفوظة تُحذف
/// كلمة مرورها معها فورًا.
protocol SecretStore: Sendable {
    func save(secret: String, account: String) throws
    func read(account: String) -> String?
    func delete(account: String)
}

struct KeychainSecretStore: SecretStore {
    private let service = "com.numan.wasla.camera"

    func save(secret: String, account: String) throws {
        guard !secret.isEmpty else { delete(account: account); return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(secret.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let match: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service, kSecAttrAccount as String: account
            ]
            let update: [String: Any] = [kSecValueData as String: Data(secret.utf8)]
            status = SecItemUpdate(match as CFDictionary, update as CFDictionary)
        }
        guard status == errSecSuccess else {
            throw CameraEngineError.protocolError(
                "تعذّر حفظ كلمة المرور في Keychain (رمز \(status))")
        }
    }

    func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// مخزن ذاكرة للاختبارات فقط — لا يُستخدم في التطبيق.
#if DEBUG
final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private var values: [String: String] = [:]
    private let lock = NSLock()

    func save(secret: String, account: String) throws {
        lock.lock(); defer { lock.unlock() }
        if secret.isEmpty { values.removeValue(forKey: account) }
        else { values[account] = secret }
    }

    func read(account: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return values[account]
    }

    func delete(account: String) {
        lock.lock(); defer { lock.unlock() }
        values.removeValue(forKey: account)
    }
}

#endif
