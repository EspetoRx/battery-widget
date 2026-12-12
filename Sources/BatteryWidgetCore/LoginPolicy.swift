import Foundation
import os

public struct LoginPolicyConfig: Codable, Sendable, Equatable {
    public static let defaultMaxAutoLoginAttempts = 3
    public static let defaultCooldown: TimeInterval = 60

    /// Maximum consecutive failed automatic re-login / renewal attempts
    /// allowed before pausing auto-recovery and requiring manual sign-in.
    public var maxAutoLoginAttempts: Int

    /// Minimum interval between automatic re-login attempts after a failure.
    public var autoLoginCooldown: TimeInterval

    /// Rolling 24-hour cap on automatic renewal attempts so the app never
    /// hammers Apple's auth endpoints even if sessions rotate frequently.
    public var maxDailyAutoLogins: Int

    /// Optional local maximum lifetime (in days) for a saved sign-in.
    /// `0` means no local limit: keep the session saved across restarts for
    /// as long as Apple allows.
    public var maxSessionLifetimeDays: Int

    public init(
        maxAutoLoginAttempts: Int = LoginPolicyConfig.defaultMaxAutoLoginAttempts,
        autoLoginCooldown: TimeInterval = LoginPolicyConfig.defaultCooldown,
        maxDailyAutoLogins: Int? = nil,
        maxSessionLifetimeDays: Int = 0
    ) {
        let clampedAttempts = max(1, maxAutoLoginAttempts)
        self.maxAutoLoginAttempts = clampedAttempts
        self.autoLoginCooldown = max(0, autoLoginCooldown)
        self.maxDailyAutoLogins = max(clampedAttempts, maxDailyAutoLogins ?? max(clampedAttempts * 4, 12))
        self.maxSessionLifetimeDays = max(0, maxSessionLifetimeDays)
    }
}

public enum AutoLoginDecision: Sendable, Equatable {
    case allowed
    case thresholdReached
    case dailyLimitReached
    case cooldownActive(retryAfter: TimeInterval)
}

public struct LoginPolicyState: Codable, Sendable, Equatable {
    public var hasSignedInBefore: Bool
    public var consecutiveAutoLoginFailures: Int
    public var autoLoginAttemptDates: [Date]
    public var lastAutoLoginAttemptAt: Date?
    public var lastSuccessfulAuthAt: Date?
    public var config: LoginPolicyConfig

    public init(
        hasSignedInBefore: Bool = false,
        consecutiveAutoLoginFailures: Int = 0,
        autoLoginAttemptDates: [Date] = [],
        lastAutoLoginAttemptAt: Date? = nil,
        lastSuccessfulAuthAt: Date? = nil,
        config: LoginPolicyConfig = LoginPolicyConfig()
    ) {
        self.hasSignedInBefore = hasSignedInBefore
        self.consecutiveAutoLoginFailures = consecutiveAutoLoginFailures
        self.autoLoginAttemptDates = autoLoginAttemptDates
        self.lastAutoLoginAttemptAt = lastAutoLoginAttemptAt
        self.lastSuccessfulAuthAt = lastSuccessfulAuthAt
        self.config = config
    }
}

public protocol LoginPolicyPersistence: Sendable {
    func load() -> LoginPolicyState?
    func save(_ state: LoginPolicyState)
    func clear()
}

public struct UserDefaultsLoginPolicyPersistence: LoginPolicyPersistence, @unchecked Sendable {
    private let defaults: UserDefaults
    private let key: String

    public init(
        defaults: UserDefaults = .standard,
        key: String = "dev.lucascarvalho.BatteryWidget.loginPolicy"
    ) {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> LoginPolicyState? {
        guard let data = defaults.data(forKey: key) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LoginPolicyState.self, from: data)
    }

    public func save(_ state: LoginPolicyState) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(state) else { return }
        defaults.set(data, forKey: key)
    }

    public func clear() {
        defaults.removeObject(forKey: key)
    }
}

public final class InMemoryLoginPolicyPersistence: LoginPolicyPersistence, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<LoginPolicyState?>(initialState: nil)

    public init(initialState: LoginPolicyState? = nil) {
        self.lock.withLock { $0 = initialState }
    }

    public func load() -> LoginPolicyState? {
        lock.withLock { $0 }
    }

    public func save(_ state: LoginPolicyState) {
        lock.withLock { $0 = state }
    }

    public func clear() {
        lock.withLock { $0 = nil }
    }
}

/// Enforces session retention and automatic re-login thresholds so the user
/// stays signed in across computer restarts without risking account lockouts
/// from unbounded automatic login loops.
public final class LoginPolicyStore: Sendable {
    private let persistence: any LoginPolicyPersistence
    private let stateLock: OSAllocatedUnfairLock<LoginPolicyState>

    private static let logger = Logger(
        subsystem: "dev.lucascarvalho.BatteryWidget",
        category: "LoginPolicy"
    )

    public init(
        persistence: any LoginPolicyPersistence = UserDefaultsLoginPolicyPersistence(),
        defaultConfig: LoginPolicyConfig = LoginPolicyConfig()
    ) {
        self.persistence = persistence
        let initial = persistence.load() ?? LoginPolicyState(config: defaultConfig)
        self.stateLock = OSAllocatedUnfairLock(initialState: initial)
    }

    public var snapshot: LoginPolicyState {
        stateLock.withLock { $0 }
    }

    public var hasSignedInBefore: Bool {
        stateLock.withLock { $0.hasSignedInBefore }
    }

    public var isThresholdReached: Bool {
        stateLock.withLock {
            $0.consecutiveAutoLoginFailures >= $0.config.maxAutoLoginAttempts
        }
    }

    public func updateConfig(
        maxAutoLoginAttempts: Int? = nil,
        maxSessionLifetimeDays: Int? = nil,
        autoLoginCooldown: TimeInterval? = nil
    ) {
        let updated = stateLock.withLock { state -> LoginPolicyState in
            let attempts = maxAutoLoginAttempts ?? state.config.maxAutoLoginAttempts
            let cooldown = autoLoginCooldown ?? state.config.autoLoginCooldown
            let lifetime = maxSessionLifetimeDays ?? state.config.maxSessionLifetimeDays
            state.config = LoginPolicyConfig(
                maxAutoLoginAttempts: attempts,
                autoLoginCooldown: cooldown,
                maxSessionLifetimeDays: lifetime
            )
            return state
        }
        persistence.save(updated)
    }

    public func isSessionLifetimeExpired(_ session: Session, now: Date = .now) -> Bool {
        let days = stateLock.withLock { $0.config.maxSessionLifetimeDays }
        guard days > 0 else { return false }
        let origin = session.authenticatedAt ?? session.savedAt
        return now.timeIntervalSince(origin) > TimeInterval(days) * 86_400
    }

    public func canAttemptAutoLogin(now: Date = .now) -> AutoLoginDecision {
        stateLock.withLock { state in
            if state.consecutiveAutoLoginFailures >= state.config.maxAutoLoginAttempts {
                return .thresholdReached
            }

            let cutoff = now.addingTimeInterval(-86_400)
            let recentAttempts = state.autoLoginAttemptDates.filter { $0 > cutoff }
            if recentAttempts.count >= state.config.maxDailyAutoLogins {
                return .dailyLimitReached
            }

            if let lastAttempt = state.lastAutoLoginAttemptAt,
               state.consecutiveAutoLoginFailures > 0 {
                let elapsed = now.timeIntervalSince(lastAttempt)
                if elapsed < state.config.autoLoginCooldown {
                    return .cooldownActive(retryAfter: state.config.autoLoginCooldown - elapsed)
                }
            }

            return .allowed
        }
    }

    public func recordAutoLoginAttempt(now: Date = .now) {
        let updated = stateLock.withLock { state -> LoginPolicyState in
            let cutoff = now.addingTimeInterval(-86_400)
            state.autoLoginAttemptDates = state.autoLoginAttemptDates.filter { $0 > cutoff }
            state.autoLoginAttemptDates.append(now)
            state.lastAutoLoginAttemptAt = now
            return state
        }
        persistence.save(updated)
    }

    public func recordAutoLoginFailure(now: Date = .now) {
        let updated = stateLock.withLock { state -> LoginPolicyState in
            state.consecutiveAutoLoginFailures += 1
            return state
        }
        Self.logger.info(
            "auto-login failure \(updated.consecutiveAutoLoginFailures, privacy: .public)/\(updated.config.maxAutoLoginAttempts, privacy: .public)"
        )
        persistence.save(updated)
    }

    public func recordSuccessfulRefresh(now: Date = .now) {
        let updated = stateLock.withLock { state -> LoginPolicyState in
            state.hasSignedInBefore = true
            state.consecutiveAutoLoginFailures = 0
            state.lastSuccessfulAuthAt = now
            return state
        }
        persistence.save(updated)
    }

    public func recordManualLogin(now: Date = .now) {
        let updated = stateLock.withLock { state -> LoginPolicyState in
            state.hasSignedInBefore = true
            state.consecutiveAutoLoginFailures = 0
            state.autoLoginAttemptDates = []
            state.lastAutoLoginAttemptAt = nil
            state.lastSuccessfulAuthAt = now
            return state
        }
        persistence.save(updated)
    }

    public func resetForSignOut() {
        let updated = stateLock.withLock { state -> LoginPolicyState in
            let config = state.config
            state = LoginPolicyState(config: config)
            return state
        }
        persistence.save(updated)
    }
}
