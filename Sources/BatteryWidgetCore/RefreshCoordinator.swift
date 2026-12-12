import Foundation
import Security
import os

public enum SessionRenewalResult: Sendable, Equatable {
    case renewed(Session)
    case noStoredWebSession
    case interactiveLoginRequired
    case timedOut
    case transientFailure(String)
}

public protocol SessionRenewing: Sendable {
    func renewSession(
        rejectedSignature: String?,
        previousSession: Session?
    ) async -> SessionRenewalResult
}

public actor RefreshCoordinator {
    private let client: FindMyClient
    private let sessionStore: any SessionStoring
    private let snapshotStore: SnapshotStore
    private let loginPolicy: LoginPolicyStore
    private let sessionRenewer: (any SessionRenewing)?
    private var inFlight: Task<DeviceSnapshot, Error>?

    /// How long a successful `validate` is trusted. Refreshes reuse the cached
    /// Find My URL in between; a rejected request triggers revalidation, so
    /// this does not need to be short (and calling `validate` on every refresh
    /// makes Apple more likely to rate-limit the account).
    private static let validationTTL: TimeInterval = 1_800

    private static let logger = Logger(
        subsystem: "dev.lucascarvalho.BatteryWidget",
        category: "Coordinator"
    )

    public init(
        client: FindMyClient = FindMyClient(),
        sessionStore: any SessionStoring = SessionStore(),
        snapshotStore: SnapshotStore = SnapshotStore(),
        loginPolicy: LoginPolicyStore = LoginPolicyStore(),
        sessionRenewer: (any SessionRenewing)? = nil
    ) {
        self.client = client
        self.sessionStore = sessionStore
        self.snapshotStore = snapshotStore
        self.loginPolicy = loginPolicy
        self.sessionRenewer = sessionRenewer
    }

    public func refresh() async throws -> DeviceSnapshot {
        if let inFlight {
            return try await inFlight.value
        }

        let task = Task { try await self.performRefresh() }
        inFlight = task

        defer { inFlight = nil }
        return try await task.value
    }

    public func cachedSnapshot() -> DeviceSnapshot? {
        snapshotStore.load()
    }

    public func hasSession() -> Bool {
        sessionStore.load() != nil
    }

    public func clearSession() {
        sessionStore.clear()
        loginPolicy.resetForSignOut()
    }

    private func performRefresh() async throws -> DeviceSnapshot {
        let loadResult = await loadSessionWithBootRetry()
        var session: Session

        switch loadResult {
        case .loaded(let loaded):
            if loginPolicy.isSessionLifetimeExpired(loaded) {
                Self.logger.info("saved session exceeded configured lifetime threshold")
                throw FindMyError.sessionLifetimeExpired
            }
            session = loaded

        case .notFound, .unavailable, .decodingFailed:
            // Keychain might have been invalidated by a rebuild/re-sign or be
            // absent even though WebKit still holds a trusted Apple session.
            // Try silent WebKit recovery before asking the user to sign in.
            session = try await attemptSilentRenewal(
                rejectedSignature: nil,
                previousSession: nil,
                missingKeychain: true
            )
        }

        var didValidate = false
        do {
            if needsValidation(session) {
                didValidate = true
                session = try await validate(session)
            }
            let result = try await client.fetchDevices(session)
            try sessionStore.save(result.session)
            loginPolicy.recordSuccessfulRefresh()
            return makeSnapshot(result.devices, session: result.session)
        } catch FindMyError.sessionExpired {
            if !didValidate {
                // The Find My host or its web session cookies can rotate, and Apple
                // sometimes answers a valid request with a transient 421/450. Do
                // not discard the stored session on the first rejection: fetch a
                // fresh Find My URL and retry once before attempting silent renewal.
                Self.logger.info("refresh rejected; revalidating session")
                do {
                    session = try await validate(session)
                    let result = try await client.fetchDevices(session)
                    try sessionStore.save(result.session)
                    loginPolicy.recordSuccessfulRefresh()
                    Self.logger.info("refresh recovered after revalidation")
                    return makeSnapshot(result.devices, session: result.session)
                } catch FindMyError.sessionExpired {
                    Self.logger.info("revalidation rejected; attempting silent session renewal")
                }
            } else {
                Self.logger.info("validation rejected; attempting silent session renewal")
            }
        }

        let renewed = try await attemptSilentRenewal(
            rejectedSignature: session.authCookieSignature,
            previousSession: session,
            missingKeychain: false
        )

        do {
            let result = try await client.fetchDevices(renewed)
            try sessionStore.save(result.session)
            loginPolicy.recordSuccessfulRefresh()
            Self.logger.info("refresh recovered after silent renewal")
            return makeSnapshot(result.devices, session: result.session)
        } catch FindMyError.sessionExpired {
            loginPolicy.recordAutoLoginFailure()
            Self.logger.error("refresh rejected after silent renewal")
            throw loginPolicy.isThresholdReached
                ? FindMyError.autoLoginThresholdReached
                : FindMyError.sessionExpired
        }
    }

    private func attemptSilentRenewal(
        rejectedSignature: String?,
        previousSession: Session?,
        missingKeychain: Bool
    ) async throws -> Session {
        guard let sessionRenewer else {
            throw missingKeychain ? FindMyError.notAuthenticated : FindMyError.sessionExpired
        }

        switch loginPolicy.canAttemptAutoLogin() {
        case .allowed:
            break
        case .thresholdReached, .dailyLimitReached:
            Self.logger.info("auto-login blocked by policy threshold")
            throw FindMyError.autoLoginThresholdReached
        case .cooldownActive:
            Self.logger.info("auto-login skipped during cooldown")
            throw missingKeychain ? FindMyError.notAuthenticated : FindMyError.sessionExpired
        }

        let outcome = await sessionRenewer.renewSession(
            rejectedSignature: rejectedSignature,
            previousSession: previousSession
        )

        switch outcome {
        case .renewed(var renewed):
            loginPolicy.recordAutoLoginAttempt()
            if renewed.authenticatedAt == nil {
                renewed.authenticatedAt = previousSession?.authenticatedAt
                    ?? previousSession?.savedAt
                    ?? .now
            }
            try sessionStore.save(renewed)
            return renewed

        case .noStoredWebSession:
            throw missingKeychain ? FindMyError.notAuthenticated : FindMyError.sessionExpired

        case .interactiveLoginRequired:
            loginPolicy.recordAutoLoginAttempt()
            loginPolicy.recordAutoLoginFailure()
            throw loginPolicy.isThresholdReached
                ? FindMyError.autoLoginThresholdReached
                : FindMyError.sessionExpired

        case .timedOut:
            loginPolicy.recordAutoLoginAttempt()
            loginPolicy.recordAutoLoginFailure()
            if loginPolicy.isThresholdReached {
                throw FindMyError.autoLoginThresholdReached
            }
            throw FindMyError.network("Timed out while renewing the iCloud session.")

        case .transientFailure(let message):
            throw FindMyError.network(message)
        }
    }

    private func loadSessionWithBootRetry() async -> SessionLoadResult {
        let delays: [Duration] = [.seconds(1.5), .seconds(2.5)]
        var result = sessionStore.loadResult()
        var attempt = 0
        while case .unavailable(let status) = result,
              status == errSecInteractionNotAllowed,
              attempt < delays.count {
            Self.logger.info("keychain unavailable at startup; retrying")
            try? await Task.sleep(for: delays[attempt])
            attempt += 1
            result = sessionStore.loadResult()
        }
        return result
    }

    private func needsValidation(_ session: Session) -> Bool {
        guard session.findmeURL != nil, let validatedAt = session.validatedAt else {
            return true
        }
        return Date().timeIntervalSince(validatedAt) > Self.validationTTL
    }

    /// Validates the web session. A rejected validation is retried once after a
    /// short pause because a 421 from Apple is often a temporary throttle.
    private func validate(_ session: Session) async throws -> Session {
        do {
            let validated = try await client.validate(session)
            try sessionStore.save(validated)
            return validated
        } catch FindMyError.sessionExpired {
            try await Task.sleep(for: .seconds(2))
            let validated = try await client.validate(session)
            try sessionStore.save(validated)
            return validated
        }
    }

    private func makeSnapshot(
        _ devices: [FindMyDevice],
        session: Session
    ) -> DeviceSnapshot {
        let snapshot = DeviceSnapshot(
            devices: devices.map { DeviceMapper.map($0) },
            fetchedAt: .now,
            accountName: session.accountName
        )
        try? snapshotStore.save(snapshot)
        return snapshot
    }
}
