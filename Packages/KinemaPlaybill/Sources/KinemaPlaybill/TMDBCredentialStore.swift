import Foundation
import Security

@MainActor
enum TMDBCredentialStore {
    private static let service = "io.kinema.playbill"
    private static let account = "tmdb-api-key"
    private static let legacyDefaultsKey = "playbill.tmdbAPIKey"
    private static var cachedValue: String?
    private static var didLoad = false

    static var value: String {
        if didLoad { return cachedValue ?? "" }
        didLoad = true

        if let stored = readKeychain(), !stored.isEmpty {
            cachedValue = stored
            UserDefaults.standard.removeObject(forKey: legacyDefaultsKey)
            return stored
        }

        let legacy = UserDefaults.standard.string(forKey: legacyDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !legacy.isEmpty {
            writeKeychain(legacy)
            cachedValue = legacy
        }
        UserDefaults.standard.removeObject(forKey: legacyDefaultsKey)
        return cachedValue ?? ""
    }

    static func set(_ newValue: String, synchronize: Bool = true) {
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != value else { return }
        cachedValue = trimmed.isEmpty ? nil : trimmed
        didLoad = true
        UserDefaults.standard.removeObject(forKey: legacyDefaultsKey)

        if trimmed.isEmpty {
            deleteKeychain()
        } else {
            writeKeychain(trimmed)
        }

        if synchronize {
            PlaybillCloudSync.shared.noteTMDBCredentialChanged()
        }
    }

    private static func baseQuery() -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain] = true
        #endif
        return query
    }

    private static func readKeychain() -> String? {
        var query = baseQuery()
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func writeKeychain(_ value: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query = baseQuery()
        let update: [CFString: Any] = [kSecValueData: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        guard status == errSecItemNotFound else { return }

        var attributes = query
        attributes[kSecValueData] = data
        attributes[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attributes as CFDictionary, nil)
    }

    private static func deleteKeychain() {
        SecItemDelete(baseQuery() as CFDictionary)
    }
}
