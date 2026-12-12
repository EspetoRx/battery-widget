import AppKit
import BatteryWidgetCore
import Combine
import Foundation

enum PanelSize: String, CaseIterable, Identifiable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var size: NSSize {
        switch self {
        case .small: return NSSize(width: 320, height: 460)
        case .medium: return NSSize(width: 360, height: 560)
        case .large: return NSSize(width: 420, height: 680)
        }
    }

    var localizedName: String {
        switch self {
        case .small: return NSLocalizedString("Small", comment: "Panel size")
        case .medium: return NSLocalizedString("Medium", comment: "Panel size")
        case .large: return NSLocalizedString("Large", comment: "Panel size")
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    private enum Keys {
        static let refreshInterval = "refreshInterval"
        static let panelOpacity = "panelOpacity"
        static let alwaysOnTop = "alwaysOnTop"
        static let panelSize = "panelSize"
        static let maxAutoLoginAttempts = "maxAutoLoginAttempts"
        static let sessionLifetimeDays = "sessionLifetimeDays"
    }

    private let defaults = UserDefaults.standard
    private let loginPolicy: LoginPolicyStore

    @Published var refreshInterval: TimeInterval {
        didSet { defaults.set(refreshInterval, forKey: Keys.refreshInterval) }
    }

    @Published var panelOpacity: Double {
        didSet { defaults.set(panelOpacity, forKey: Keys.panelOpacity) }
    }

    @Published var alwaysOnTop: Bool {
        didSet { defaults.set(alwaysOnTop, forKey: Keys.alwaysOnTop) }
    }

    @Published var panelSize: PanelSize {
        didSet { defaults.set(panelSize.rawValue, forKey: Keys.panelSize) }
    }

    @Published var launchAtLogin: Bool {
        didSet { LoginItem.setEnabled(launchAtLogin) }
    }

    @Published var maxAutoLoginAttempts: Int {
        didSet {
            defaults.set(maxAutoLoginAttempts, forKey: Keys.maxAutoLoginAttempts)
            loginPolicy.updateConfig(maxAutoLoginAttempts: maxAutoLoginAttempts)
        }
    }

    @Published var sessionLifetimeDays: Int {
        didSet {
            defaults.set(sessionLifetimeDays, forKey: Keys.sessionLifetimeDays)
            loginPolicy.updateConfig(maxSessionLifetimeDays: sessionLifetimeDays)
        }
    }

    init(loginPolicy: LoginPolicyStore = LoginPolicyStore()) {
        let defaults = UserDefaults.standard
        self.loginPolicy = loginPolicy
        self.refreshInterval = defaults.object(forKey: Keys.refreshInterval) as? Double ?? 300
        self.panelOpacity = defaults.object(forKey: Keys.panelOpacity) as? Double ?? 0.96
        self.alwaysOnTop = defaults.object(forKey: Keys.alwaysOnTop) as? Bool ?? true
        self.panelSize = PanelSize(rawValue: defaults.string(forKey: Keys.panelSize) ?? "") ?? .medium
        self.launchAtLogin = LoginItem.isEnabled

        let storedAttempts = defaults.object(forKey: Keys.maxAutoLoginAttempts) as? Int
            ?? LoginPolicyConfig.defaultMaxAutoLoginAttempts
        let clampedAttempts = max(1, storedAttempts)
        let storedLifetime = max(0, defaults.object(forKey: Keys.sessionLifetimeDays) as? Int ?? 0)
        self.maxAutoLoginAttempts = clampedAttempts
        self.sessionLifetimeDays = storedLifetime

        loginPolicy.updateConfig(
            maxAutoLoginAttempts: clampedAttempts,
            maxSessionLifetimeDays: storedLifetime
        )
    }
}
