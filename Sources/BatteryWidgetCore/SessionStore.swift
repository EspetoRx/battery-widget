import Foundation
import Security
import os

public enum SessionLoadResult: Sendable, Equatable {
    case loaded(Session)
    case notFound
    case unavailable(OSStatus)
    case decodingFailed
}

public protocol SessionStoring: Sendable {
    func save(_ session: Session) throws
    func load() -> Session?
    func loadResult() -> SessionLoadResult
    func clear()
}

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
public struct SessionStore: SessionStoring, Sendable {
    private let service: String
    private let account: String

    private static let logger = Logger(
        subsystem: "dev.lucascarvalho.BatteryWidget",
        category: "SessionStore"
    )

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

        // Update the payload in place first. Deleting the item before adding it
        // again would destroy a valid session whenever the new write fails
        // (for example while the login keychain is locked).
        var status = SecItemUpdate(
            baseQuery as CFDictionary,
            [kSecValueData: data] as CFDictionary
        )

        if status == errSecAuthFailed || status == errSecInteractionNotAllowed {
            // The app was rebuilt/re-signed (common with ad-hoc builds), so the
            // old item's ACL no longer matches. Replace the item instead of
            // leaving the account permanently disconnected.
            Self.logger.info(
                "keychain update denied with status \(status, privacy: .public); replacing item"
            )
            let deleteStatus = SecItemDelete(baseQuery as CFDictionary)
            if deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound {
                status = errSecItemNotFound
            }
        }

        if status == errSecItemNotFound {
            var query = baseQuery
            query[kSecValueData] = data
            query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

            status = SecItemAdd(query as CFDictionary, nil)
            if status == errSecDuplicateItem {
                status = SecItemUpdate(
                    baseQuery as CFDictionary,
                    [kSecValueData: data] as CFDictionary
                )
            }
            if status == errSecParam || status == errSecDecode {
                // Some keychain configurations do not accept kSecAttrAccessible.
                query.removeValue(forKey: kSecAttrAccessible)
                status = SecItemAdd(query as CFDictionary, nil)
            }
        }

        guard status == errSecSuccess else {
            Self.logger.error("keychain save failed with status \(status, privacy: .public)")
            throw SessionStoreError.keychain(status)
        }
    }

    public func load() -> Session? {
        if case .loaded(let session) = loadResult() {
            return session
        }
        return nil
    }

    public func loadResult() -> SessionLoadResult {
        var query = baseQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            if status == errSecItemNotFound {
                return .notFound
            }
            Self.logger.info(
                "keychain load returned status \(status, privacy: .public)"
            )
            return .unavailable(status)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let session = try? decoder.decode(Session.self, from: data) else {
            return .decodingFailed
        }
        return .loaded(session)
    }

    public func clear() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}
