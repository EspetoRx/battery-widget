import Foundation

/// Persists the last successful snapshot so the panel can open offline.
/// This file contains device names and locations, never credentials.
public struct SnapshotStore: Sendable {
    public let directoryURL: URL
    public let snapshotURL: URL

    public init(directoryURL: URL? = nil) {
        let base = directoryURL
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first!
                .appendingPathComponent("BatteryWidget", isDirectory: true)
        self.directoryURL = base
        self.snapshotURL = base.appendingPathComponent("snapshot.json")
    }

    public func load() -> DeviceSnapshot? {
        guard let data = try? Data(contentsOf: snapshotURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(DeviceSnapshot.self, from: data)
    }

    public func save(_ snapshot: DeviceSnapshot) throws {
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        try data.write(to: snapshotURL, options: [.atomic])
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: snapshotURL.path
        )
    }

    public func clear() {
        try? FileManager.default.removeItem(at: snapshotURL)
    }
}
