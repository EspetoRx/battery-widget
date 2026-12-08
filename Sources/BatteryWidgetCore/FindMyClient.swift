import Foundation

public enum FindMyError: LocalizedError, Sendable, Equatable {
    case notAuthenticated
    case sessionExpired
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

/// Minimal client for the private Find My web service used by iCloud.com.
/// This is not a public Apple API and can change without notice.
public struct FindMyClient: @unchecked Sendable {
    private let session: URLSession

    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.timeoutIntervalForRequest = 20
            configuration.timeoutIntervalForResource = 30
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
    }

    /// Validates the web session and resolves the Find My service URL.
    public func validate(_ session: Session) async throws -> Session {
        guard let url = URL(string: "https://setup.icloud.com/setup/ws/1/validate") else {
            throw FindMyError.invalidResponse
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data("null".utf8)
        addHeaders(to: &request, cookies: session.cookies)

        let (data, response) = try await perform(request)
        try Self.check(response: response, data: data)

        let decoded: ValidateResponse
        do {
            decoded = try JSONDecoder().decode(ValidateResponse.self, from: data)
        } catch {
            throw FindMyError.decoding(error.localizedDescription)
        }

        guard let findmeURL = decoded.webservices?.findme?.url else {
            throw FindMyError.noFindMeService
        }

        var updated = session
        updated.findmeURL = findmeURL
        updated.dsid = decoded.dsInfo?.dsid?.value ?? session.dsid
        updated.accountName = decoded.dsInfo?.appleId
            ?? decoded.dsInfo?.fullName
            ?? session.accountName
        updated.validatedAt = .now
        return updated
    }

    /// Refreshes the device list, including battery and last known location.
    public func fetchDevices(_ session: Session) async throws -> [FindMyDevice] {
        guard let findmeURL = session.findmeURL else {
            throw FindMyError.noFindMeService
        }

        let url = findmeURL.appendingPathComponent("fmipservice/client/web/refreshClient")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(RefreshRequest())
        addHeaders(to: &request, cookies: session.cookies)

        let (data, response) = try await perform(request)
        try Self.check(response: response, data: data)

        let decoded: RefreshResponse
        do {
            decoded = try JSONDecoder().decode(RefreshResponse.self, from: data)
        } catch {
            throw FindMyError.decoding(error.localizedDescription)
        }

        return decoded.content ?? []
    }

    // MARK: - Helpers

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch let error as FindMyError {
            throw error
        } catch {
            throw FindMyError.network(error.localizedDescription)
        }
    }

    private func addHeaders(to request: inout URLRequest, cookies: [CookieData]) {
        request.setValue("https://www.icloud.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.icloud.com/", forHTTPHeaderField: "Referer")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

        let header = cookies
            .filter { !$0.value.isEmpty }
            .map(\.headerFragment)
            .joined(separator: "; ")
        if !header.isEmpty {
            request.setValue(header, forHTTPHeaderField: "Cookie")
        }
    }

    private static func check(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw FindMyError.invalidResponse
        }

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
