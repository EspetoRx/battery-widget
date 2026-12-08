import BatteryWidgetCore
import Combine
import Foundation
import os

@MainActor
final class DeviceStore: ObservableObject {
    @Published private(set) var snapshot: DeviceSnapshot?
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    @Published var needsLogin = false
    @Published var selectedDeviceID: String?
    @Published private(set) var accountName: String?

    private let coordinator: RefreshCoordinator
    private let snapshotStore: SnapshotStore
    private let sessionStore: SessionStore
    private var hasLoadedCache = false

    private static let logger = Logger(
        subsystem: "dev.lucascarvalho.BatteryWidget",
        category: "DeviceStore"
    )

    init(
        coordinator: RefreshCoordinator = RefreshCoordinator(),
        snapshotStore: SnapshotStore = SnapshotStore(),
        sessionStore: SessionStore = SessionStore()
    ) {
        self.coordinator = coordinator
        self.snapshotStore = snapshotStore
        self.sessionStore = sessionStore
    }

    var devices: [AppleDevice] {
        snapshot?.devices ?? []
    }

    var devicesWithLocation: [AppleDevice] {
        devices.filter { $0.location != nil }
    }

    var selectedDevice: AppleDevice? {
        guard let selectedDeviceID else { return nil }
        return devices.first { $0.id == selectedDeviceID }
    }

    var lowestBatteryDevice: AppleDevice? {
        devices
            .filter { $0.battery != nil }
            .min { ($0.battery ?? 101) < ($1.battery ?? 101) }
    }

    func loadCache() {
        guard !hasLoadedCache else { return }
        hasLoadedCache = true

        snapshot = snapshotStore.load()
        accountName = snapshot?.accountName
        if sessionStore.load() == nil {
            needsLogin = true
        }
        if selectedDeviceID == nil {
            selectedDeviceID = lowestBatteryDevice?.id ?? devices.first?.id
        }
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            let snapshot = try await coordinator.refresh()
            self.snapshot = snapshot
            self.accountName = snapshot.accountName
            self.needsLogin = false
            self.errorMessage = nil

            if selectedDeviceID == nil
                || !snapshot.devices.contains(where: { $0.id == selectedDeviceID }) {
                selectedDeviceID = lowestBatteryDevice?.id ?? snapshot.devices.first?.id
            }
        } catch let error as FindMyError {
            switch error {
            case .notAuthenticated:
                Self.logger.info("no stored session; sign-in required")
                needsLogin = true
                errorMessage = nil
            case .sessionExpired:
                // Keep the stored cookies: if Apple only throttled the request,
                // a later revalidation can still recover without a full web
                // sign-in. The panel offers a sign-in button instead of
                // reopening the login window on every transient failure.
                Self.logger.error("session rejected by Apple after revalidation")
                needsLogin = true
                errorMessage = nil
            case .noFindMeService:
                Self.logger.error("Find My is not available for this account")
                errorMessage = NSLocalizedString(
                    "Find My is not available for this account.",
                    comment: "Find My disabled"
                )
            default:
                Self.logger.error("refresh failed: \(String(describing: error), privacy: .public)")
                errorMessage = NSLocalizedString(
                    "Could not refresh. Check your connection and try again.",
                    comment: "Generic refresh error"
                )
            }
        } catch {
            Self.logger.error("refresh failed: \(String(describing: error), privacy: .public)")
            errorMessage = NSLocalizedString(
                "Could not refresh. Check your connection and try again.",
                comment: "Generic refresh error"
            )
        }
    }

    func logout() {
        snapshotStore.clear()
        snapshot = nil
        accountName = nil
        selectedDeviceID = nil
        needsLogin = true
        errorMessage = nil
        Task { await coordinator.clearSession() }
    }

    func setAccountName(_ name: String?) {
        accountName = name
    }
}
