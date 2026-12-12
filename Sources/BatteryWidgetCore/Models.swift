import Foundation

// MARK: - Device

public enum DeviceKind: String, Codable, Sendable, CaseIterable {
    case mac
    case iphone
    case ipad
    case watch
    case airpods
    case headphones
    case mouse
    case keyboard
    case trackpad
    case appleTV
    case homePod
    case other

    public var symbolName: String {
        switch self {
        case .mac: return "laptopcomputer"
        case .iphone: return "iphone"
        case .ipad: return "ipad"
        case .watch: return "applewatch"
        case .airpods: return "airpods"
        case .headphones: return "headphones"
        case .mouse: return "computermouse"
        case .keyboard: return "keyboard"
        case .trackpad: return "rectangle.and.hand.point.up.left"
        case .appleTV: return "appletv"
        case .homePod: return "homepod"
        case .other: return "questionmark.circle"
        }
    }
}

public struct DeviceLocation: Codable, Sendable, Equatable {
    public var latitude: Double
    public var longitude: Double
    public var timestamp: Date
    public var horizontalAccuracy: Double?
    public var isOld: Bool

    public init(
        latitude: Double,
        longitude: Double,
        timestamp: Date,
        horizontalAccuracy: Double? = nil,
        isOld: Bool = false
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.timestamp = timestamp
        self.horizontalAccuracy = horizontalAccuracy
        self.isOld = isOld
    }
}

public struct AppleDevice: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var model: String
    public var kind: DeviceKind
    /// 0...100. `nil` means the account did not report a battery level.
    public var battery: Int?
    public var isCharging: Bool?
    public var location: DeviceLocation?
    public var locationEnabled: Bool
    public var isCurrentDevice: Bool
    public var lastFetched: Date

    public init(
        id: String,
        name: String,
        model: String,
        kind: DeviceKind,
        battery: Int?,
        isCharging: Bool?,
        location: DeviceLocation?,
        locationEnabled: Bool,
        isCurrentDevice: Bool,
        lastFetched: Date
    ) {
        self.id = id
        self.name = name
        self.model = model
        self.kind = kind
        self.battery = battery
        self.isCharging = isCharging
        self.location = location
        self.locationEnabled = locationEnabled
        self.isCurrentDevice = isCurrentDevice
        self.lastFetched = lastFetched
    }
}

public struct DeviceSnapshot: Codable, Sendable, Equatable {
    public var devices: [AppleDevice]
    public var fetchedAt: Date
    public var accountName: String?

    public init(devices: [AppleDevice], fetchedAt: Date, accountName: String?) {
        self.devices = devices
        self.fetchedAt = fetchedAt
        self.accountName = accountName
    }

    public static let empty = DeviceSnapshot(devices: [], fetchedAt: .distantPast, accountName: nil)
}

// MARK: - Session

/// A serialisable cookie. We keep our own type instead of `HTTPCookie` so the
/// session can cross concurrency domains and be stored in the Keychain as JSON.
public struct CookieData: Codable, Sendable, Equatable {
    public var name: String
    public var value: String
    public var domain: String
    public var path: String
    public var expiresAt: Date?
    public var isSecure: Bool
    public var isHTTPOnly: Bool

    public init(
        name: String,
        value: String,
        domain: String,
        path: String,
        expiresAt: Date? = nil,
        isSecure: Bool = true,
        isHTTPOnly: Bool = false
    ) {
        self.name = name
        self.value = value
        self.domain = domain
        self.path = path
        self.expiresAt = expiresAt
        self.isSecure = isSecure
        self.isHTTPOnly = isHTTPOnly
    }

    public init(cookie: HTTPCookie) {
        self.init(
            name: cookie.name,
            value: cookie.value,
            domain: cookie.domain,
            path: cookie.path,
            expiresAt: cookie.expiresDate,
            isSecure: cookie.isSecure,
            isHTTPOnly: cookie.isHTTPOnly
        )
    }

    public var headerFragment: String {
        "\(name)=\(value)"
    }

    /// Rebuilds the cookie for `URLSession`'s in-memory cookie storage.
    public var httpCookie: HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: domain,
            .path: path,
            .secure: isSecure ? "TRUE" : "FALSE"
        ]
        if let expiresAt {
            properties[.expires] = expiresAt
        }
        return HTTPCookie(properties: properties)
    }
}

public struct Session: Codable, Sendable, Equatable {
    public var cookies: [CookieData]
    public var dsid: String?
    public var findmeURL: URL?
    public var accountName: String?
    public var savedAt: Date
    public var validatedAt: Date?
    /// Timestamp of the last interactive sign-in by the user. Preserved across
    /// silent token renewals and cookie rotations.
    public var authenticatedAt: Date?

    public init(
        cookies: [CookieData],
        dsid: String? = nil,
        findmeURL: URL? = nil,
        accountName: String? = nil,
        savedAt: Date = .now,
        validatedAt: Date? = nil,
        authenticatedAt: Date? = nil
    ) {
        self.cookies = cookies
        self.dsid = dsid
        self.findmeURL = findmeURL
        self.accountName = accountName
        self.savedAt = savedAt
        self.validatedAt = validatedAt
        self.authenticatedAt = authenticatedAt
    }

    public var cookieHeader: String {
        activeCookies()
            .map(\.headerFragment)
            .joined(separator: "; ")
    }

    /// Canonical signature of the primary iCloud authentication cookies, used
    /// to detect when Apple has rotated or issued fresh webauth tokens.
    public var authCookieSignature: String {
        Self.authSignature(from: activeCookies())
    }

    public static func authSignature(from cookies: [CookieData]) -> String {
        cookies
            .filter {
                !$0.value.isEmpty
                    && ($0.name.hasPrefix("X-APPLE-WEBAUTH")
                        || $0.name == "X-APPLE-DS-WEB-SESSION-TOKEN")
            }
            .sorted { ($0.name, $0.domain, $0.path) < ($1.name, $1.domain, $1.path) }
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: ";")
    }

    /// Cookies that may still be sent. Expired cookies are dropped, and an
    /// identical cookie (same name, domain and path) keeps its last value.
    /// Cookies with the same name but different paths are kept: that is how
    /// HTTP scoping works.
    public func activeCookies(now: Date = .now) -> [CookieData] {
        var byKey: [String: CookieData] = [:]
        for cookie in cookies where !cookie.value.isEmpty {
            if let expiry = cookie.expiresAt, expiry <= now {
                continue
            }
            byKey[Self.key(cookie)] = cookie
        }
        return byKey.values.sorted { ($0.name, $0.domain, $0.path) < ($1.name, $1.domain, $1.path) }
    }

    /// Merges cookies returned by Apple with the stored session. A newer cookie
    /// with the same name/domain/path replaces the old one.
    public func merging(_ newCookies: [CookieData], now: Date = .now) -> Session {
        var byKey: [String: CookieData] = [:]
        for cookie in cookies {
            byKey[Self.key(cookie)] = cookie
        }
        for cookie in newCookies {
            byKey[Self.key(cookie)] = cookie
        }

        var copy = self
        copy.cookies = byKey.values
            .filter { cookie in
                guard let expiry = cookie.expiresAt else { return true }
                return expiry > now
            }
            .sorted { ($0.name, $0.domain, $0.path) < ($1.name, $1.domain, $1.path) }
        return copy
    }

    private static func key(_ cookie: CookieData) -> String {
        "\(cookie.name)|\(cookie.domain)|\(cookie.path)"
    }
}
