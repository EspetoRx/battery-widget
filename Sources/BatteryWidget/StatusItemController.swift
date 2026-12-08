import AppKit
import BatteryWidgetCore
import Combine

@MainActor
final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let store: DeviceStore
    private let settings: AppSettings
    private let actions: PanelActions
    private var cancellables = Set<AnyCancellable>()

    init(store: DeviceStore, settings: AppSettings, actions: PanelActions) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.store = store
        self.settings = settings
        self.actions = actions
        super.init()
    }

    func install() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageLeading

        store.$snapshot
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.update() }
            }
            .store(in: &cancellables)

        store.$needsLogin
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.update() }
            }
            .store(in: &cancellables)

        settings.$menuBarDeviceID
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.update() }
            }
            .store(in: &cancellables)

        update()
    }

    private var menuBarDevice: AppleDevice? {
        if let id = settings.menuBarDeviceID,
           let device = store.devices.first(where: { $0.id == id }) {
            return device
        }
        return store.lowestBatteryDevice
    }

    private func update() {
        guard let button = statusItem.button else { return }

        if store.needsLogin {
            button.image = symbol("person.crop.circle.badge.questionmark")
            button.attributedTitle = NSAttributedString(string: "")
            button.toolTip = NSLocalizedString(
                "Sign in to see your devices",
                comment: "Status item tooltip"
            )
            return
        }

        guard let device = menuBarDevice else {
            button.image = symbol("battery.0")
            button.attributedTitle = NSAttributedString(
                string: " —",
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)]
            )
            button.toolTip = NSLocalizedString(
                "No battery information",
                comment: "Status item tooltip"
            )
            return
        }

        button.image = symbol(device.battery.map(Formatting.symbolName(for:)) ?? "battery.0")

        if let battery = device.battery {
            button.attributedTitle = NSAttributedString(
                string: " \(battery)%",
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                    .foregroundColor: Formatting.nsColor(for: battery)
                ]
            )
        } else {
            button.attributedTitle = NSAttributedString(
                string: " —",
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)]
            )
        }

        button.toolTip = "\(device.name) · \(Formatting.detailLine(device))"
    }

    private func symbol(_ name: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        image?.isTemplate = true
        return image
    }

    @objc private func handleClick(_ sender: Any?) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            actions.togglePanel()
        }
    }

    private func showMenu() {
        let menu = buildMenu()
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let toggle = NSMenuItem(
            title: NSLocalizedString("Show/Hide Panel", comment: "Menu item"),
            action: #selector(togglePanel),
            keyEquivalent: ""
        )
        toggle.target = self
        menu.addItem(toggle)

        let refresh = NSMenuItem(
            title: NSLocalizedString("Refresh Now", comment: "Menu item"),
            action: #selector(refreshNow),
            keyEquivalent: "r"
        )
        refresh.target = self
        refresh.isEnabled = !store.needsLogin
        menu.addItem(refresh)

        menu.addItem(.separator())

        let deviceMenu = NSMenu()
        let automatic = NSMenuItem(
            title: NSLocalizedString("Lowest battery", comment: "Menu bar device option"),
            action: #selector(selectMenuBarDevice(_:)),
            keyEquivalent: ""
        )
        automatic.target = self
        automatic.state = settings.menuBarDeviceID == nil ? .on : .off
        deviceMenu.addItem(automatic)

        if !store.devices.isEmpty {
            deviceMenu.addItem(.separator())
            for device in store.devices {
                let item = NSMenuItem(
                    title: device.name,
                    action: #selector(selectMenuBarDevice(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = device.id
                item.state = settings.menuBarDeviceID == device.id ? .on : .off
                deviceMenu.addItem(item)
            }
        }

        let deviceItem = NSMenuItem(
            title: NSLocalizedString("Menu Bar Device", comment: "Menu item"),
            action: nil,
            keyEquivalent: ""
        )
        deviceItem.submenu = deviceMenu
        menu.addItem(deviceItem)

        menu.addItem(.separator())

        if store.needsLogin {
            let signIn = NSMenuItem(
                title: NSLocalizedString("Sign in…", comment: "Menu item"),
                action: #selector(signIn),
                keyEquivalent: ""
            )
            signIn.target = self
            menu.addItem(signIn)
        } else {
            let signOut = NSMenuItem(
                title: NSLocalizedString("Sign out of iCloud", comment: "Menu item"),
                action: #selector(signOut),
                keyEquivalent: ""
            )
            signOut.target = self
            menu.addItem(signOut)
        }

        let settingsItem = NSMenuItem(
            title: NSLocalizedString("Settings…", comment: "Menu item"),
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: NSLocalizedString("Quit BatteryWidget", comment: "Menu item"),
            action: #selector(quit),
            keyEquivalent: "q"
        )
        quit.target = self
        menu.addItem(quit)

        return menu
    }

    @objc private func togglePanel() { actions.togglePanel() }
    @objc private func refreshNow() { actions.refresh() }
    @objc private func signIn() { actions.signIn() }
    @objc private func signOut() { actions.signOut() }
    @objc private func openSettings() { actions.openSettings() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func selectMenuBarDevice(_ sender: NSMenuItem) {
        settings.menuBarDeviceID = sender.representedObject as? String
        update()
    }
}
