import Foundation

public actor RefreshCoordinator {
    private let client: FindMyClient
    private let sessionStore: SessionStore
    private let snapshotStore: SnapshotStore
    private var inFlight: Task<DeviceSnapshot, Error>?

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

        let needsValidation = session.findmeURL == nil
            || session.validatedAt == nil
            || Date().timeIntervalSince(session.validatedAt!) > 3_600

        if needsValidation {
            session = try await client.validate(session)
            try sessionStore.save(session)
        }

        let devices = try await client.fetchDevices(session)
        let snapshot = DeviceSnapshot(
            devices: devices.map { DeviceMapper.map($0) },
            fetchedAt: .now,
            accountName: session.accountName
        )

        try? snapshotStore.save(snapshot)
        return snapshot
    }
}
