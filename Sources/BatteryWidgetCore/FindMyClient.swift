import Foundation
import os

public enum FindMyError: LocalizedError, Sendable, Equatable {
    case notAuthenticated
    case sessionExpired
    case autoLoginThresholdReached
    case sessionLifetimeExpired
    case noFindMeService
    case http(Int, String)
    case invalidResponse
    case network(String)
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .notAuthenticated:
            return "Not signed in to an Apple Account."
        case .sessionExpired:
            return "The iCloud session expired."
        case .autoLoginThresholdReached:
            return "Maximum automatic sign-in attempts reached."
        case .sessionLifetimeExpired:
            return "The saved session reached its configured lifetime limit."
        case .noFindMeService:
            return "Find My is not available for this account."
        case .http(let status, let body):
            return "Apple returned HTTP \(status). \(body)"
        case .invalidResponse:
            return "Apple returned an invalid response."
        case .network(let message):
            return "Network error: \(message)"
        case .decoding(let message):
            return "Could not read Apple's response: \(message)"
        }
    }
}

public struct FindMyResult: Sendable {
    public var devices: [FindMyDevice]
    public var session: Session

    public init(devices: [FindMyDevice], session: Session) {
        self.devices = devices
        self.session = session
    }
}

/// Minimal client for the private Find My web service used by iCloud.com.
/// This is not a public Apple API and can change without notice.
///
/// Cookies are kept in the ephemeral `URLSession` cookie storage so Apple's
/// `Set-Cookie` rotations are captured automatically. In particular, the
/// Find My host and its `X-APPLE-WEBAUTH-*` tokens can rotate during a session.
public struct FindMyClient: @unchecked Sendable {
    private let session: URLSession
    private let cookieStorage: HTTPCookieStorage

    private static let logger = Logger(
        subsystem: "dev.lucascarvalho.BatteryWidget",
        category: "FindMy"
    )

    public static let defaultUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Safari/605.1.15"

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
            self.cookieStorage = session.configuration.httpCookieStorage ?? .shared
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 20
            configuration.timeoutIntervalForResource = 30
            configuration.waitsForConnectivity = false
            configuration.httpShouldSetCookies = true
            configuration.httpCookieAcceptPolicy = .always
            // `.ephemeral` provides an in-memory cookie storage, so tokens are
            // never written to disk by URLSession.
            self.cookieStorage = configuration.httpCookieStorage ?? .shared
            self.session = URLSession(configuration: configuration)
        }
    }

    /// Validates the web session and resolves the current Find My service URL.
    public func validate(_ session: Session) async throws -> Session {
        guard let url = URL(string: "https://setup.icloud.com/setup/ws/1/validate") else {
            throw FindMyError.invalidResponse
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data("null".utf8)
        addHeaders(to: &request)
        seedCookies(session.cookies, for: url)

        let (data, response) = try await perform(request)
        try Self.check(response: response, data: data, operation: "validate")

        var updated = collectCookies(into: session)

        let decoded: ValidateResponse
        do {
            decoded = try JSONDecoder().decode(ValidateResponse.self, from: data)
        } catch {
            throw FindMyError.decoding(error.localizedDescription)
        }

        guard let findmeURL = decoded.webservices?.findme?.url else {
            throw FindMyError.noFindMeService
        }

        updated.findmeURL = findmeURL
        updated.dsid = decoded.dsInfo?.dsid?.value ?? session.dsid
        updated.accountName = decoded.dsInfo?.appleId
            ?? decoded.dsInfo?.fullName
            ?? session.accountName
        updated.validatedAt = .now

        Self.logger.info(
            "validate ok; \(updated.cookies.count, privacy: .public) cookies stored [\(updated.cookies.map(\.name).sorted().joined(separator: ","), privacy: .public)]"
        )
        return updated
    }

    /// Refreshes the device list, including battery and last known location.
    public func fetchDevices(_ session: Session) async throws -> FindMyResult {
        guard let findmeURL = session.findmeURL else {
            throw FindMyError.noFindMeService
        }

        let url = findmeURL.appendingPathComponent("fmipservice/client/web/refreshClient")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(RefreshRequest())
        addHeaders(to: &request)
        seedCookies(session.cookies, for: url)

        let (data, response) = try await perform(request)
        try Self.check(response: response, data: data, operation: "refresh")

        let updated = collectCookies(into: session)
        let decoded: RefreshResponse
        do {
            decoded = try JSONDecoder().decode(RefreshResponse.self, from: data)
        } catch {
            throw FindMyError.decoding(error.localizedDescription)
        }

        let devices = decoded.content ?? []
        Self.logger.info(
            "refresh ok; \(devices.count, privacy: .public) devices, \(updated.cookies.count, privacy: .public) cookies stored"
        )
        return FindMyResult(devices: devices, session: updated)
    }

    // MARK: - Cookies

    private func seedCookies(_ cookies: [CookieData], for url: URL) {
        // Drop anything left from a previous request so an old token can never
        // be sent alongside the rotated one.
        for cookie in cookieStorage.cookies ?? [] where cookie.domain.lowercased().hasSuffix("icloud.com") {
            cookieStorage.deleteCookie(cookie)
        }

        // `activeCookies` drops expired entries and collapses exact duplicates.
        let httpCookies = Session(cookies: cookies).activeCookies().compactMap(\.httpCookie)
        guard !httpCookies.isEmpty else { return }
        cookieStorage.setCookies(httpCookies, for: url, mainDocumentURL: nil)
    }

    private func collectCookies(into session: Session) -> Session {
        let cookies = (cookieStorage.cookies ?? [])
            .filter { $0.domain.lowercased().hasSuffix("icloud.com") }
            .map(CookieData.init(cookie:))
        guard !cookies.isEmpty else { return session }
        return session.merging(cookies)
    }

    // MARK: - Transport

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch let error as FindMyError {
            throw error
        } catch {
            throw FindMyError.network(error.localizedDescription)
        }
    }

    private func addHeaders(to request: inout URLRequest) {
        request.setValue("https://www.icloud.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.icloud.com/", forHTTPHeaderField: "Referer")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
    }

    private static func check(
        response: URLResponse,
        data: Data,
        operation: String
    ) throws {
        guard let http = response as? HTTPURLResponse else {
            throw FindMyError.invalidResponse
        }

        logger.info(
            "\(operation, privacy: .public) returned HTTP \(http.statusCode, privacy: .public)"
        )

        switch http.statusCode {
        case 200..<300:
            return
        case 401, 421, 450:
            throw FindMyError.sessionExpired
        default:
            let body = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw FindMyError.http(http.statusCode, body)
        }
    }
}

// MARK: - Wire types

private struct RefreshRequest: Encodable {
    struct ClientContext: Encodable {
        var fmly = true
        var shouldLocate = true
        var selectedDevice = "all"
        var deviceListVersion = 1
    }

    var clientContext = ClientContext()
}

private struct RefreshResponse: Decodable {
    var content: [FindMyDevice]?
}

private struct ValidateResponse: Decodable {
    struct DSInfo: Decodable {
        var dsid: FlexibleString?
        var fullName: String?
        var appleId: String?
    }

    struct WebService: Decodable {
        var url: URL?
    }

    struct WebServices: Decodable {
        var findme: WebService?
    }

    var dsInfo: DSInfo?
    var webservices: WebServices?
}

private struct FlexibleString: Decodable {
    var value: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) {
            value = string
        } else if let int = try? container.decode(Int.self) {
            value = String(int)
        } else {
            value = nil
        }
    }
}

public struct FindMyDevice: Decodable, Sendable, Equatable {
    public var id: String
    public var name: String?
    public var deviceDisplayName: String?
    public var deviceModel: String?
    public var rawDeviceModel: String?
    public var deviceClass: String?
    public var batteryLevel: Double?
    public var batteryStatus: String?
    public var location: FindMyLocation?
    public var locationEnabled: Bool?
    public var thisDevice: Bool?

    private enum CodingKeys: String, CodingKey {
        case id, name, deviceDisplayName, deviceModel, rawDeviceModel
        case deviceClass, batteryLevel, batteryStatus, location
        case locationEnabled, thisDevice
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try? container.decode(String.self, forKey: .name)
        deviceDisplayName = try? container.decode(String.self, forKey: .deviceDisplayName)
        deviceModel = try? container.decode(String.self, forKey: .deviceModel)
        rawDeviceModel = try? container.decode(String.self, forKey: .rawDeviceModel)
        deviceClass = try? container.decode(String.self, forKey: .deviceClass)
        batteryLevel = try? container.decode(Double.self, forKey: .batteryLevel)
        batteryStatus = try? container.decode(String.self, forKey: .batteryStatus)
        location = try? container.decode(FindMyLocation.self, forKey: .location)
        locationEnabled = try? container.decode(Bool.self, forKey: .locationEnabled)
        thisDevice = try? container.decode(Bool.self, forKey: .thisDevice)
    }
}

public struct FindMyLocation: Decodable, Sendable, Equatable {
    public var latitude: Double?
    public var longitude: Double?
    /// Milliseconds since 1970.
    public var timeStamp: Double?
    public var horizontalAccuracy: Double?
    public var isOld: Bool?
    public var locationFinished: Bool?

    private enum CodingKeys: String, CodingKey {
        case latitude, longitude, timeStamp, horizontalAccuracy
        case isOld, locationFinished
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        latitude = try? container.decode(Double.self, forKey: .latitude)
        longitude = try? container.decode(Double.self, forKey: .longitude)
        timeStamp = try? container.decode(Double.self, forKey: .timeStamp)
        horizontalAccuracy = try? container.decode(Double.self, forKey: .horizontalAccuracy)
        isOld = try? container.decode(Bool.self, forKey: .isOld)
        locationFinished = try? container.decode(Bool.self, forKey: .locationFinished)
    }
}
