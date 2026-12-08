import Foundation
import Security

public enum SessionStoreError: LocalizedError {
    case encoding(Error)
    case keychain(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encoding(let error):
            return "Could not encode the session: \(error.localizedDescription)"
        case .keychain(let status):
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
            return "Keychain error \(status): \(message)"
        }
    }
}

/// Stores the iCloud web session (cookies + Find My service URL) in the login
/// Keychain. No password is ever stored.
public struct SessionStore: Sendable {
    private let service: String
    private let account: String

    public init(
        service: String = "dev.lucascarvalho.BatteryWidget.session",
        account: String = "icloud"
    ) {
        self.service = service
        self.account = account
    }

    private var baseQuery: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
    }

    public func save(_ session: Session) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data: Data
        do {
            data = try encoder.encode(session)
        } catch {
            throw SessionStoreError.encoding(error)
        }

        SecItemDelete(baseQuery as CFDictionary)

        var query = baseQuery
        query[kSecValueData] = data
        query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        var status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let values: [CFString: Any] = [
                kSecValueData: data,
                kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            ]
            status = SecItemUpdate(
                baseQuery as CFDictionary,
                values as CFDictionary
            )
        }
        if status == errSecParam || status == errSecDecode {
            // Some keychain configurations do not accept kSecAttrAccessible.
            query.removeValue(forKey: kSecAttrAccessible)
            status = SecItemAdd(query as CFDictionary, nil)
        }

        guard status == errSecSuccess else {
            throw SessionStoreError.keychain(status)
        }
    }

    public func load() -> Session? {
        var query = baseQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Session.self, from: data)
    }

    public func clear() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}
