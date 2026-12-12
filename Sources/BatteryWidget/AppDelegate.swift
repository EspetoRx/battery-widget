import AppKit
import BatteryWidgetCore
import Combine
import Network
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let loginPolicy: LoginPolicyStore
    private let sessionStore: SessionStore
    private let settings: AppSettings
    private let store: DeviceStore

    private var panelController: PanelController!
    private var statusController: StatusItemController!
    private var loginController: LoginWindowController?
    private var settingsWindow: NSWindow?
    private var refreshTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var pathMonitor: NWPathMonitor?
    private var cancellables = Set<AnyCancellable>()

    override init() {
        let loginPolicy = LoginPolicyStore()
        let sessionStore = SessionStore()
        self.loginPolicy = loginPolicy
        self.sessionStore = sessionStore
        self.settings = AppSettings(loginPolicy: loginPolicy)
        self.store = DeviceStore(
            sessionStore: sessionStore,
            loginPolicy: loginPolicy
        )
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Two copies sharing the same Keychain item will rotate Apple's session
        // cookies against each other and make the account look disconnected.
        if let bundleID = Bundle.main.bundleIdentifier {
            let currentPID = ProcessInfo.processInfo.processIdentifier
            let others = NSRunningApplication
                .runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != currentPID }
            if let existing = others.first {
                existing.activate(options: [.activateAllWindows])
                NSApp.terminate(nil)
                return
            }
        }

        NSApp.setActivationPolicy(.accessory)
        LoginItem.refreshIfEnabled()

        let actions = makeActions()
        panelController = PanelController(store: store, settings: settings, actions: actions)
        statusController = StatusItemController(store: store, actions: actions)
        statusController.install()

        store.loadCache()
        panelController.show()

        startTicker()
        observeWake()
        observeNetwork()

        Task { @MainActor in
            await performInitialStartupCheck()
        }

        // Only auto-open the login window for a true first-time sign-in.
        // Returning users should never be interrupted by repeated login popups
        // on boot or wake; the panel's "Sign in" button handles manual re-auth
        // if silent renewal cannot recover.
        store.$needsLogin
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] needsLogin in
                Task { @MainActor in
                    guard needsLogin, let self else { return }
                    if !self.loginPolicy.hasSignedInBefore,
                       self.sessionStore.load() == nil,
                       !(await SilentSessionRenewer.hasPersistentWebSession()) {
                        self.presentLogin()
                    }
                }
            }
            .store(in: &cancellables)
    }

    func applicationWillTerminate(_ notification: Notification) {
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === settingsWindow {
            settingsWindow = nil
        }
    }

    private func performInitialStartupCheck() async {
        let hasKeychain = sessionStore.load() != nil
        let hasPriorSignIn = loginPolicy.hasSignedInBefore
        let hasWebSession = await SilentSessionRenewer.hasPersistentWebSession()

        if !hasKeychain && !hasPriorSignIn && !hasWebSession {
            store.markNeedsLogin()
            presentLogin()
            return
        }

        await store.refresh()
    }

    private func makeActions() -> PanelActions {
        PanelActions(
            refresh: { [weak self] in self?.refresh(force: true) },
            signIn: { [weak self] in self?.presentLogin() },
            signOut: { [weak self] in self?.confirmSignOut() },
            openSettings: { [weak self] in self?.openSettings() },
            togglePanel: { [weak self] in
                guard let self else { return }
                self.panelController.toggle()
                if self.panelController.isVisible {
                    self.refreshIfIdle()
                }
            },
            hidePanel: { [weak self] in self?.panelController.hide() }
        )
    }

    // MARK: - Refresh

    private func refresh(force: Bool) {
        guard !store.needsLogin else { return }
        if force || shouldRefresh {
            Task { await store.refresh() }
        }
    }

    private func refreshIfIdle() {
        guard !store.needsLogin, !store.isLoading else { return }
        if shouldRefresh {
            Task { await store.refresh() }
        }
    }

    private var shouldRefresh: Bool {
        guard let fetchedAt = store.snapshot?.fetchedAt else { return true }
        return Date().timeIntervalSince(fetchedAt) >= settings.refreshInterval
    }

    private func startTicker() {
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshIfIdle() }
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func observeWake() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh(force: true) }
        }
    }

    private func observeNetwork() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in
                guard let self,
                      self.store.lastRefreshFailedDueToNetwork,
                      !self.store.needsLogin,
                      !self.store.isLoading
                else { return }
                try? await Task.sleep(for: .seconds(1))
                await self.store.refresh()
            }
        }
        monitor.start(queue: DispatchQueue(label: "dev.lucascarvalho.BatteryWidget.network"))
        pathMonitor = monitor
    }

    // MARK: - Login

    private func presentLogin() {
        if let loginController {
            loginController.present()
            return
        }

        let controller = LoginWindowController(sessionStore: sessionStore) { [weak self] session in
            Task { @MainActor in
                self?.loginController = nil
                self?.store.didCompleteManualLogin(session: session)
                await self?.store.refresh()
            }
        }
        controller.onDismiss = { [weak self] in
            Task { @MainActor in
                self?.loginController = nil
            }
        }
        loginController = controller
        controller.present()
    }

    private func confirmSignOut() {
        let alert = NSAlert()
        alert.messageText = NSLocalizedString(
            "Sign out of iCloud?",
            comment: "Sign out confirmation title"
        )
        alert.informativeText = NSLocalizedString(
            "This removes the saved session and the cached device list from this Mac.",
            comment: "Sign out confirmation message"
        )
        alert.alertStyle = .warning
        alert.addButton(withTitle: NSLocalizedString("Sign Out", comment: "Sign out button"))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Cancel button"))

        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        store.logout()
        WebSessionCleaner.clear { [weak self] in
            self?.presentLogin()
        }
    }

    // MARK: - Settings

    private func openSettings() {
        if let settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            settingsWindow.makeKeyAndOrderFront(nil)
            return
        }

        let view = SettingsView(settings: settings, store: store, actions: makeActions())
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = NSLocalizedString("Settings", comment: "Settings window title")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("BatteryWidgetSettings")
        settingsWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
