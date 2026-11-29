import Foundation
import Security

/// Per-provider API key storage. The real implementation uses the macOS
/// Keychain; tests inject an in-memory stand-in.
protocol AIKeychainStoring: AnyObject {
    func readAPIKey(for provider: AIProvider) -> String
    func saveAPIKey(_ key: String, for provider: AIProvider)
    func deleteAPIKey(for provider: AIProvider)
}

final class SystemAIKeychain: AIKeychainStoring {
    private let service = "com.edgardmello.Sektora.ai-api-keys"

    private func query(for provider: AIProvider) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
        ]
    }

    func readAPIKey(for provider: AIProvider) -> String {
        var request = query(for: provider)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let key = String(data: data, encoding: .utf8) else { return "" }
        return key
    }

    func saveAPIKey(_ key: String, for provider: AIProvider) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            deleteAPIKey(for: provider)
            return
        }
        let data = Data(trimmed.utf8)
        let base = query(for: provider)
        let status = SecItemUpdate(
            base as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if status == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    func deleteAPIKey(for provider: AIProvider) {
        SecItemDelete(query(for: provider) as CFDictionary)
    }
}
