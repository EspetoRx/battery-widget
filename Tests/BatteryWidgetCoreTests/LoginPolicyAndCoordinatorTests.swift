import Foundation
import os
import XCTest
@testable import BatteryWidgetCore

final class LoginPolicyAndCoordinatorTests: XCTestCase {
    private func makeTempSnapshotStore() -> SnapshotStore {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BatteryWidgetTests-\(UUID().uuidString)", isDirectory: true)
        return SnapshotStore(directoryURL: dir)
    }

    private func makeSession(
        token: String = "tok-1",
        authenticatedAt: Date? = .now,
        validatedAt: Date? = .now
    ) -> Session {
        Session(
            cookies: [
                CookieData(name: "X-APPLE-WEBAUTH-USER", value: "user-1", domain: ".icloud.com", path: "/"),
                CookieData(name: "X-APPLE-WEBAUTH-TOKEN", value: token, domain: ".icloud.com", path: "/")
            ],
            dsid: "123",
            findmeURL: URL(string: "https://fmip.icloud.com"),
            accountName: "user@example.com",
            savedAt: authenticatedAt ?? .now,
            validatedAt: validatedAt,
            authenticatedAt: authenticatedAt
        )
    }

    // MARK: - LoginPolicyStore

    func testAutoLoginThresholdBlocksAfterMaxFailuresAndResetsOnManualLogin() {
        let store = LoginPolicyStore(
            persistence: InMemoryLoginPolicyPersistence(),
            defaultConfig: LoginPolicyConfig(
                maxAutoLoginAttempts: 3,
                autoLoginCooldown: 0,
                maxDailyAutoLogins: 10
            )
        )

        XCTAssertEqual(store.canAttemptAutoLogin(), .allowed)
        XCTAssertFalse(store.isThresholdReached)

        store.recordAutoLoginAttempt()
        store.recordAutoLoginFailure()
        XCTAssertEqual(store.canAttemptAutoLogin(), .allowed)

        store.recordAutoLoginAttempt()
        store.recordAutoLoginFailure()
        XCTAssertEqual(store.canAttemptAutoLogin(), .allowed)

        store.recordAutoLoginAttempt()
        store.recordAutoLoginFailure()
        XCTAssertTrue(store.isThresholdReached)
        XCTAssertEqual(store.canAttemptAutoLogin(), .thresholdReached)

        store.recordManualLogin()
        XCTAssertFalse(store.isThresholdReached)
        XCTAssertEqual(store.canAttemptAutoLogin(), .allowed)
        XCTAssertTrue(store.hasSignedInBefore)
    }

    func testAutoLoginCooldownBlocksImmediateRetryAfterFailure() {
        let store = LoginPolicyStore(
            persistence: InMemoryLoginPolicyPersistence(),
            defaultConfig: LoginPolicyConfig(
                maxAutoLoginAttempts: 3,
                autoLoginCooldown: 60
            )
        )

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        store.recordAutoLoginAttempt(now: t0)
        store.recordAutoLoginFailure(now: t0)

        if case .cooldownActive(let remaining) = store.canAttemptAutoLogin(now: t0.addingTimeInterval(10)) {
            XCTAssertEqual(remaining, 50, accuracy: 0.1)
        } else {
            XCTFail("Expected cooldownActive")
        }

        XCTAssertEqual(store.canAttemptAutoLogin(now: t0.addingTimeInterval(61)), .allowed)
    }

    func testDailyLimitCapsExcessiveAutoLogins() {
        let store = LoginPolicyStore(
            persistence: InMemoryLoginPolicyPersistence(),
            defaultConfig: LoginPolicyConfig(
                maxAutoLoginAttempts: 3,
                autoLoginCooldown: 0,
                maxDailyAutoLogins: 4
            )
        )

        let base = Date(timeIntervalSince1970: 1_700_000_000)
        for i in 0..<4 {
            store.recordAutoLoginAttempt(now: base.addingTimeInterval(Double(i * 10)))
            store.recordSuccessfulRefresh(now: base.addingTimeInterval(Double(i * 10 + 1)))
        }

        XCTAssertEqual(
            store.canAttemptAutoLogin(now: base.addingTimeInterval(100)),
            .dailyLimitReached
        )
        XCTAssertEqual(
            store.canAttemptAutoLogin(now: base.addingTimeInterval(86_500)),
            .allowed
        )
    }

    func testSessionLifetimeThreshold() {
        let store = LoginPolicyStore(
            persistence: InMemoryLoginPolicyPersistence(),
            defaultConfig: LoginPolicyConfig(maxSessionLifetimeDays: 0)
        )

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let yearOld = makeSession(authenticatedAt: now.addingTimeInterval(-365 * 86_400))

        XCTAssertFalse(store.isSessionLifetimeExpired(yearOld, now: now))

        store.updateConfig(maxSessionLifetimeDays: 30)
        XCTAssertTrue(store.isSessionLifetimeExpired(yearOld, now: now))

        let recent = makeSession(authenticatedAt: now.addingTimeInterval(-5 * 86_400))
        XCTAssertFalse(store.isSessionLifetimeExpired(recent, now: now))
    }

    func testAuthCookieSignatureIsDeterministic() {
        let s1 = makeSession(token: "abc")
        let s2 = makeSession(token: "xyz")
        XCTAssertNotEqual(s1.authCookieSignature, s2.authCookieSignature)
        XCTAssertTrue(s1.authCookieSignature.contains("X-APPLE-WEBAUTH-TOKEN=abc"))
    }

    // MARK: - RefreshCoordinator

    func testCoordinatorRecoversMissingKeychainUsingSilentRenewer() async throws {
        let renewedSession = makeSession(token: "fresh-token", authenticatedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let sessionStore = InMemorySessionStore(initial: .notFound)
        let policy = LoginPolicyStore(
            persistence: InMemoryLoginPolicyPersistence(),
            defaultConfig: LoginPolicyConfig(maxAutoLoginAttempts: 3, autoLoginCooldown: 0)
        )
        let renewer = MockSessionRenewer(results: [.renewed(renewedSession)])
        let client = makeMockClient { request in
            let url = request.url!
            if url.path.contains("refreshClient") {
                return (200, Data(#"{"content":[{"id":"dev-1","name":"iPhone","deviceClass":"iPhone","batteryLevel":0.85}]}"#.utf8))
            }
            return (200, Data(#"{"dsInfo":{"appleId":"user@example.com","dsid":"123"},"webservices":{"findme":{"url":"https://fmip.icloud.com"}}}"#.utf8))
        }

        let coordinator = RefreshCoordinator(
            client: client,
            sessionStore: sessionStore,
            snapshotStore: makeTempSnapshotStore(),
            loginPolicy: policy,
            sessionRenewer: renewer
        )

        let snapshot = try await coordinator.refresh()
        XCTAssertEqual(snapshot.devices.count, 1)
        XCTAssertEqual(snapshot.devices.first?.battery, 85)
        XCTAssertEqual(sessionStore.load()?.authCookieSignature.contains("fresh-token"), true)
        XCTAssertEqual(policy.snapshot.consecutiveAutoLoginFailures, 0)
        XCTAssertTrue(policy.hasSignedInBefore)
    }

    func testCoordinatorSilentlyRenewsExpiredTokenOnStartupWithoutRequiringLogin() async throws {
        let oldAuthDate = Date(timeIntervalSince1970: 1_690_000_000)
        let oldSession = makeSession(token: "expired-token", authenticatedAt: oldAuthDate, validatedAt: oldAuthDate)
        let freshSession = makeSession(token: "fresh-token", authenticatedAt: nil, validatedAt: .now)

        let sessionStore = InMemorySessionStore(initial: .loaded(oldSession))
        let policy = LoginPolicyStore(
            persistence: InMemoryLoginPolicyPersistence(),
            defaultConfig: LoginPolicyConfig(maxAutoLoginAttempts: 3, autoLoginCooldown: 0)
        )
        let renewer = MockSessionRenewer(results: [.renewed(freshSession)])

        let client = makeMockClient { request in
            let cookieHeader = request.value(forHTTPHeaderField: "Cookie") ?? ""
            let url = request.url!
            if url.path.contains("validate") {
                return (421, Data())
            }
            if url.path.contains("refreshClient") {
                if cookieHeader.contains("fresh-token") || renewer.callCount > 0 {
                    return (200, Data(#"{"content":[{"id":"mac-1","name":"MacBook","deviceClass":"Mac","batteryLevel":0.9}]}"#.utf8))
                }
                return (401, Data())
            }
            return (404, Data())
        }

        let coordinator = RefreshCoordinator(
            client: client,
            sessionStore: sessionStore,
            snapshotStore: makeTempSnapshotStore(),
            loginPolicy: policy,
            sessionRenewer: renewer
        )

        let snapshot = try await coordinator.refresh()
        XCTAssertEqual(snapshot.devices.first?.id, "mac-1")
        XCTAssertEqual(renewer.callCount, 1)
        // Preserves the original interactive authenticatedAt timestamp across silent renewals.
        XCTAssertEqual(sessionStore.load()?.authenticatedAt, oldAuthDate)
    }

    func testCoordinatorStopsAtMaxAutoLoginThreshold() async {
        let oldSession = makeSession(token: "expired-token", authenticatedAt: .now, validatedAt: .distantPast)
        let sessionStore = InMemorySessionStore(initial: .loaded(oldSession))
        let policy = LoginPolicyStore(
            persistence: InMemoryLoginPolicyPersistence(),
            defaultConfig: LoginPolicyConfig(maxAutoLoginAttempts: 2, autoLoginCooldown: 0)
        )
        let renewer = MockSessionRenewer(results: [
            .interactiveLoginRequired,
            .interactiveLoginRequired,
            .interactiveLoginRequired
        ])

        let client = makeMockClient { _ in (421, Data()) }
        let coordinator = RefreshCoordinator(
            client: client,
            sessionStore: sessionStore,
            snapshotStore: makeTempSnapshotStore(),
            loginPolicy: policy,
            sessionRenewer: renewer
        )

        do {
            _ = try await coordinator.refresh()
            XCTFail("Expected first failure")
        } catch let error as FindMyError {
            XCTAssertEqual(error, .sessionExpired)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        do {
            _ = try await coordinator.refresh()
            XCTFail("Expected threshold error on second failure")
        } catch let error as FindMyError {
            XCTAssertEqual(error, .autoLoginThresholdReached)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        // Third refresh should be blocked by policy without calling renewer again.
        do {
            _ = try await coordinator.refresh()
            XCTFail("Expected threshold error")
        } catch let error as FindMyError {
            XCTAssertEqual(error, .autoLoginThresholdReached)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertEqual(renewer.callCount, 2)
    }

    func testCoordinatorEnforcesConfiguredSessionLifetimeThreshold() async {
        let oldDate = Date(timeIntervalSinceNow: -40 * 86_400)
        let oldSession = makeSession(token: "tok", authenticatedAt: oldDate, validatedAt: .now)
        let sessionStore = InMemorySessionStore(initial: .loaded(oldSession))
        let policy = LoginPolicyStore(
            persistence: InMemoryLoginPolicyPersistence(),
            defaultConfig: LoginPolicyConfig(maxSessionLifetimeDays: 30)
        )
        let renewer = MockSessionRenewer(results: [.renewed(makeSession(token: "new"))])
        let coordinator = RefreshCoordinator(
            client: makeMockClient { _ in (200, Data()) },
            sessionStore: sessionStore,
            snapshotStore: makeTempSnapshotStore(),
            loginPolicy: policy,
            sessionRenewer: renewer
        )

        do {
            _ = try await coordinator.refresh()
            XCTFail("Expected sessionLifetimeExpired")
        } catch let error as FindMyError {
            XCTAssertEqual(error, .sessionLifetimeExpired)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertEqual(renewer.callCount, 0)
    }

    // MARK: - Helpers

    private func makeMockClient(
        handler: @escaping @Sendable (URLRequest) -> (Int, Data)
    ) -> FindMyClient {
        MockURLProtocol.setHandler(handler)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return FindMyClient(session: URLSession(configuration: config))
    }
}

private final class InMemorySessionStore: SessionStoring, @unchecked Sendable {
    private let lock: OSAllocatedUnfairLock<SessionLoadResult>

    init(initial: SessionLoadResult) {
        self.lock = OSAllocatedUnfairLock(initialState: initial)
    }

    func save(_ session: Session) throws {
        lock.withLock { $0 = .loaded(session) }
    }

    func load() -> Session? {
        if case .loaded(let session) = loadResult() {
            return session
        }
        return nil
    }

    func loadResult() -> SessionLoadResult {
        lock.withLock { $0 }
    }

    func clear() {
        lock.withLock { $0 = .notFound }
    }
}

private final class MockSessionRenewer: SessionRenewing, @unchecked Sendable {
    private struct State: Sendable {
        var results: [SessionRenewalResult]
        var calls = 0
    }

    private let lock: OSAllocatedUnfairLock<State>

    init(results: [SessionRenewalResult]) {
        self.lock = OSAllocatedUnfairLock(initialState: State(results: results))
    }

    var callCount: Int {
        lock.withLock { $0.calls }
    }

    func renewSession(
        rejectedSignature: String?,
        previousSession: Session?
    ) async -> SessionRenewalResult {
        lock.withLock { state in
            state.calls += 1
            if state.results.isEmpty {
                return .interactiveLoginRequired
            }
            return state.results.removeFirst()
        }
    }
}

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let handlerLock = OSAllocatedUnfairLock<(@Sendable (URLRequest) -> (Int, Data))?>(
        initialState: nil
    )

    static func setHandler(_ handler: @escaping @Sendable (URLRequest) -> (Int, Data)) {
        handlerLock.withLock { $0 = handler }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handlerLock.withLock({ $0 }),
              let url = request.url
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let (status, data) = handler(request)
        let response = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: nil,
            headerFields: nil
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
