import Foundation
import os

public actor RefreshCoordinator {
    private let client: FindMyClient
    private let sessionStore: SessionStore
    private let snapshotStore: SnapshotStore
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
        sessionStore: SessionStore = SessionStore(),
        snapshotStore: SnapshotStore = SnapshotStore()
    ) {
        self.client = client
        self.sessionStore = sessionStore
        self.snapshotStore = snapshotStore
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
    }

    private func performRefresh() async throws -> DeviceSnapshot {
        guard var session = sessionStore.load() else {
            throw FindMyError.notAuthenticated
        }

        do {
            if needsValidation(session) {
                session = try await validate(session)
            }
            let result = try await client.fetchDevices(session)
            try sessionStore.save(result.session)
            return makeSnapshot(result.devices, session: result.session)
        } catch FindMyError.sessionExpired {
            // The Find My host or its web session cookies can rotate, and Apple
            // sometimes answers a valid request with a transient 421/450. Do
            // not discard the stored session on the first rejection: fetch a
            // fresh Find My URL and retry once before asking for a new login.
            Self.logger.info("refresh rejected; revalidating session")
            session = try await validate(session)
        }

        do {
            let result = try await client.fetchDevices(session)
            try sessionStore.save(result.session)
            Self.logger.info("refresh recovered after revalidation")
            return makeSnapshot(result.devices, session: result.session)
        } catch FindMyError.sessionExpired {
            Self.logger.error("refresh rejected again after revalidation")
            throw FindMyError.sessionExpired
        }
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
