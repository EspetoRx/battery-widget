import AppKit
import BatteryWidgetCore
import Foundation
import WebKit
import os

/// Silently refreshes an expired iCloud web session using Apple's persistent
/// cookies and "Trust this browser" state stored in `WKWebsiteDataStore.default()`.
/// No window is ever shown and focus is never stolen.
final class SilentSessionRenewer: SessionRenewing, @unchecked Sendable {
    private static let logger = Logger(
        subsystem: "dev.lucascarvalho.BatteryWidget",
        category: "SilentRenewal"
    )

    static func hasPersistentWebSession() async -> Bool {
        await hasStoredAppleCookies()
    }

    @MainActor
    private static func hasStoredAppleCookies() async -> Bool {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        return cookies.contains { isAppleOrICloudCookie($0) }
    }

    func renewSession(
        rejectedSignature: String?,
        previousSession: Session?
    ) async -> SessionRenewalResult {
        await renewSessionOnMainActor(
            rejectedSignature: rejectedSignature,
            previousSession: previousSession
        )
    }

    @MainActor
    private func renewSessionOnMainActor(
        rejectedSignature: String?,
        previousSession: Session?
    ) async -> SessionRenewalResult {
        let existingCookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        guard existingCookies.contains(where: Self.isAppleOrICloudCookie) else {
            Self.logger.info("no persistent Apple/iCloud cookies in WebKit store")
            return .noStoredWebSession
        }

        // Fast path: if Keychain was lost or replaced (e.g., after rebuild)
        // while WebKit still holds a different/unrejected iCloud token,
        // validate those cookies directly before spinning up a WebView.
        let existingRelevant = existingCookies.filter {
            $0.domain.lowercased().hasSuffix("icloud.com") && !$0.value.isEmpty
        }
        let existingNames = Set(existingRelevant.map(\.name))
        if existingNames.contains("X-APPLE-WEBAUTH-USER"),
           existingNames.contains("X-APPLE-WEBAUTH-TOKEN") {
            let candidate = Session(
                cookies: existingRelevant.map(CookieData.init(cookie:)),
                authenticatedAt: previousSession?.authenticatedAt ?? previousSession?.savedAt ?? .now
            )
            let signature = candidate.authCookieSignature
            if rejectedSignature == nil || signature != rejectedSignature {
                do {
                    let validated = try await FindMyClient().validate(candidate)
                    Self.logger.info("session recovered directly from WebKit cookies")
                    return .renewed(validated)
                } catch FindMyError.noFindMeService {
                    return .renewed(candidate)
                } catch FindMyError.network(let message) {
                    return .transientFailure(message)
                } catch {
                    Self.logger.info("direct WebKit cookie validation failed; loading iCloud page")
                }
            }
        }

        let runner = SilentWebRenewalRunner(
            rejectedSignature: rejectedSignature,
            previousSession: previousSession
        )
        return await runner.run()
    }

    fileprivate static func isAppleOrICloudCookie(_ cookie: HTTPCookie) -> Bool {
        guard !cookie.value.isEmpty else { return false }
        let domain = cookie.domain.lowercased()
        return domain == "icloud.com"
            || domain.hasSuffix(".icloud.com")
            || domain == "apple.com"
            || domain.hasSuffix(".apple.com")
    }
}

@MainActor
private final class SilentWebRenewalRunner: NSObject, WKNavigationDelegate {
    private static let logger = Logger(
        subsystem: "dev.lucascarvalho.BatteryWidget",
        category: "SilentRenewal"
    )

    private let rejectedSignature: String?
    private let previousSession: Session?

    private var webView: WKWebView?
    private var pollTimer: Timer?
    private var timeoutTask: Task<Void, Never>?
    private var continuation: CheckedContinuation<SessionRenewalResult, Never>?

    private var isFinished = false
    private var isValidating = false
    private var lastCandidateSignature: String?
    private var lastValidationAt: Date?
    private var didFinishAt: Date?
    private var loginHostEnteredAt: Date?

    init(rejectedSignature: String?, previousSession: Session?) {
        self.rejectedSignature = rejectedSignature
        self.previousSession = previousSession
        super.init()
    }

    func run() async -> SessionRenewalResult {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            start()
        }
    }

    private func start() {
        guard let url = URL(string: "https://www.icloud.com/") else {
            finish(with: .transientFailure("Invalid iCloud URL."))
            return
        }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()

        let webView = WKWebView(
            frame: NSRect(x: 0, y: 0, width: 480, height: 640),
            configuration: configuration
        )
        webView.navigationDelegate = self
        webView.customUserAgent = FindMyClient.defaultUserAgent
        self.webView = webView

        let timer = Timer(
            timeInterval: 1.0,
            target: self,
            selector: #selector(poll),
            userInfo: nil,
            repeats: true
        )
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer

        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard let self, !self.isFinished else { return }
            Self.logger.info("silent session renewal timed out")
            self.finish(with: .timedOut)
        }

        Self.logger.info("starting silent iCloud session renewal")
        webView.load(URLRequest(url: url))
    }

    @objc private func poll() {
        checkState()
    }

    private func checkState() {
        guard !isFinished, !isValidating, let webView else { return }

        if let host = webView.url?.host?.lowercased() {
            if host == "idmsa.apple.com" || host == "appleid.apple.com" {
                if loginHostEnteredAt == nil {
                    loginHostEnteredAt = .now
                } else if let entered = loginHostEnteredAt,
                          !webView.isLoading,
                          Date().timeIntervalSince(entered) >= 4 {
                    Self.logger.info("silent renewal redirected to interactive Apple login page")
                    finish(with: .interactiveLoginRequired)
                    return
                }
            } else {
                loginHostEnteredAt = nil
            }
        }

        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            Task { @MainActor in
                self?.handle(cookies)
            }
        }
    }

    private func handle(_ cookies: [HTTPCookie]) {
        guard !isFinished, !isValidating, let webView else { return }

        let relevant = cookies.filter {
            $0.domain.lowercased().hasSuffix("icloud.com") && !$0.value.isEmpty
        }
        let names = Set(relevant.map(\.name))

        guard names.contains("X-APPLE-WEBAUTH-USER"),
              names.contains("X-APPLE-WEBAUTH-TOKEN"),
              let host = webView.url?.host?.lowercased(),
              host == "icloud.com" || host.hasSuffix(".icloud.com")
        else {
            lastCandidateSignature = nil
            checkIfIdleOnICloudSignInPage(webView)
            return
        }

        let candidate = Session(
            cookies: relevant.map(CookieData.init(cookie:)),
            authenticatedAt: previousSession?.authenticatedAt ?? previousSession?.savedAt ?? .now
        )
        let signature = candidate.authCookieSignature

        if signature != lastCandidateSignature {
            lastCandidateSignature = signature
            return
        }

        if let rejectedSignature, signature == rejectedSignature {
            // Wait until Apple rotates the token or the page settles.
            if let didFinishAt, !webView.isLoading, Date().timeIntervalSince(didFinishAt) >= 6 {
                Self.logger.info("iCloud page finished without rotating rejected token")
                finish(with: .interactiveLoginRequired)
            }
            return
        }

        if let lastValidationAt, Date().timeIntervalSince(lastValidationAt) < 3 {
            return
        }
        lastValidationAt = .now
        isValidating = true

        Task { [weak self] in
            do {
                let validated = try await FindMyClient().validate(candidate)
                await MainActor.run {
                    guard let self else { return }
                    self.isValidating = false
                    Self.logger.info("silent session renewal succeeded")
                    self.finish(with: .renewed(validated))
                }
            } catch FindMyError.noFindMeService {
                await MainActor.run {
                    guard let self else { return }
                    self.isValidating = false
                    self.finish(with: .renewed(candidate))
                }
            } catch FindMyError.network(let message) {
                await MainActor.run {
                    guard let self else { return }
                    self.isValidating = false
                    self.finish(with: .transientFailure(message))
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.isValidating = false
                    self.lastCandidateSignature = nil
                }
            }
        }
    }

    private func checkIfIdleOnICloudSignInPage(_ webView: WKWebView) {
        guard let didFinishAt,
              !webView.isLoading,
              Date().timeIntervalSince(didFinishAt) >= 6
        else {
            return
        }
        Self.logger.info("iCloud page idle without auth tokens; interactive login required")
        finish(with: .interactiveLoginRequired)
    }

    private func finish(with result: SessionRenewalResult) {
        guard !isFinished else { return }
        isFinished = true

        pollTimer?.invalidate()
        pollTimer = nil
        timeoutTask?.cancel()
        timeoutTask = nil

        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil

        continuation?.resume(returning: result)
        continuation = nil
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        didFinishAt = .now
        checkState()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavigationError(error)
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        handleNavigationError(error)
    }

    private func handleNavigationError(_ error: Error) {
        let nsError = error as NSError
        // Redirects routinely cancel the previous frame load (-999) or trigger WebKit 102.
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
            return
        }
        Self.logger.error("silent renewal navigation failed: \(error.localizedDescription, privacy: .public)")
        finish(with: .transientFailure(error.localizedDescription))
    }
}
