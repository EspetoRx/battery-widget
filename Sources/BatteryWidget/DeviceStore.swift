import BatteryWidgetCore
import Combine
import Foundation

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
                needsLogin = true
                errorMessage = nil
            case .sessionExpired:
                needsLogin = true
                errorMessage = nil
                await coordinator.clearSession()
            case .noFindMeService:
                errorMessage = NSLocalizedString(
                    "Find My is not available for this account.",
                    comment: "Find My disabled"
                )
            default:
                errorMessage = NSLocalizedString(
                    "Could not refresh. Check your connection and try again.",
                    comment: "Generic refresh error"
                )
            }
        } catch {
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
