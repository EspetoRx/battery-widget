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
    @Published private(set) var loginThresholdReached = false
    @Published private(set) var lastRefreshFailedDueToNetwork = false
    @Published var selectedDeviceID: String?
    @Published private(set) var accountName: String?

    private let coordinator: RefreshCoordinator
    private let snapshotStore: SnapshotStore
    private let sessionStore: SessionStore
    private let loginPolicy: LoginPolicyStore
    private var hasLoadedCache = false

    private static let logger = Logger(
        subsystem: "dev.lucascarvalho.BatteryWidget",
        category: "DeviceStore"
    )

    init(
        coordinator: RefreshCoordinator? = nil,
        snapshotStore: SnapshotStore = SnapshotStore(),
        sessionStore: SessionStore = SessionStore(),
        loginPolicy: LoginPolicyStore = LoginPolicyStore()
    ) {
        self.snapshotStore = snapshotStore
        self.sessionStore = sessionStore
        self.loginPolicy = loginPolicy
        self.coordinator = coordinator ?? RefreshCoordinator(
            sessionStore: sessionStore,
            snapshotStore: snapshotStore,
            loginPolicy: loginPolicy,
            sessionRenewer: SilentSessionRenewer()
        )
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
        loginThresholdReached = loginPolicy.isThresholdReached
        if selectedDeviceID == nil {
            selectedDeviceID = lowestBatteryDevice?.id ?? devices.first?.id
        }
    }

    func markNeedsLogin() {
        needsLogin = true
        loginThresholdReached = loginPolicy.isThresholdReached
        errorMessage = nil
    }

    func didCompleteManualLogin(session: Session) {
        loginPolicy.recordManualLogin()
        needsLogin = false
        loginThresholdReached = false
        lastRefreshFailedDueToNetwork = false
        errorMessage = nil
        if let name = session.accountName, !name.isEmpty {
            accountName = name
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
            self.loginThresholdReached = false
            self.lastRefreshFailedDueToNetwork = false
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
                loginThresholdReached = false
                lastRefreshFailedDueToNetwork = false
                errorMessage = nil
            case .sessionExpired:
                Self.logger.error("session rejected by Apple after revalidation and silent renewal")
                needsLogin = true
                loginThresholdReached = loginPolicy.isThresholdReached
                lastRefreshFailedDueToNetwork = false
                errorMessage = nil
            case .autoLoginThresholdReached:
                Self.logger.error("auto-login attempt threshold reached; manual sign-in required")
                needsLogin = true
                loginThresholdReached = true
                lastRefreshFailedDueToNetwork = false
                errorMessage = nil
            case .sessionLifetimeExpired:
                Self.logger.info("saved session reached configured lifetime threshold")
                needsLogin = true
                loginThresholdReached = false
                lastRefreshFailedDueToNetwork = false
                errorMessage = NSLocalizedString(
                    "Your saved session reached its configured limit. Please sign in again.",
                    comment: "Session lifetime limit error"
                )
            case .noFindMeService:
                Self.logger.error("Find My is not available for this account")
                lastRefreshFailedDueToNetwork = false
                errorMessage = NSLocalizedString(
                    "Find My is not available for this account.",
                    comment: "Find My disabled"
                )
            case .network:
                Self.logger.error("network error during refresh: \(String(describing: error), privacy: .public)")
                lastRefreshFailedDueToNetwork = true
                errorMessage = NSLocalizedString(
                    "Could not refresh. Check your connection and try again.",
                    comment: "Generic refresh error"
                )
            default:
                Self.logger.error("refresh failed: \(String(describing: error), privacy: .public)")
                lastRefreshFailedDueToNetwork = false
                errorMessage = NSLocalizedString(
                    "Could not refresh. Check your connection and try again.",
                    comment: "Generic refresh error"
                )
            }
        } catch {
            Self.logger.error("refresh failed: \(String(describing: error), privacy: .public)")
            lastRefreshFailedDueToNetwork = false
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
        loginThresholdReached = false
        lastRefreshFailedDueToNetwork = false
        errorMessage = nil
        Task { await coordinator.clearSession() }
    }

    func setAccountName(_ name: String?) {
        accountName = name
    }
}
