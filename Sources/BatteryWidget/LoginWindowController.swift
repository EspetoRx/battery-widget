import AppKit
import BatteryWidgetCore
import WebKit

@MainActor
final class LoginWindowController: NSWindowController, WKNavigationDelegate, NSWindowDelegate {
    private let webView: WKWebView
    private let sessionStore: SessionStore
    private let onAuthenticated: @MainActor (Session) -> Void
    private var pollTimer: Timer?
    private var isFinishing = false
    private var didLoad = false
    private var isValidating = false
    private var lastCandidateSignature: String?
    private var lastValidationAt: Date?

    var onDismiss: (@MainActor () -> Void)?

    init(sessionStore: SessionStore, onAuthenticated: @escaping @MainActor (Session) -> Void) {
        self.sessionStore = sessionStore
        self.onAuthenticated = onAuthenticated

        let configuration = WKWebViewConfiguration()
        // Use the persistent data store so Apple's "Keep me signed in" and
        // "Trust this browser" cookies/storage survive reboots and rebuilds,
        // allowing silent background session renewal without repeated logins.
        configuration.websiteDataStore = .default()

        let webView = WKWebView(
            frame: NSRect(x: 0, y: 0, width: 480, height: 640),
            configuration: configuration
        )
        self.webView = webView

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = NSLocalizedString("Sign in to iCloud", comment: "Login window title")
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 420, height: 560)
        window.center()

        super.init(window: window)

        window.contentView = webView
        window.delegate = self
        webView.navigationDelegate = self
        webView.customUserAgent = FindMyClient.defaultUserAgent
        webView.allowsBackForwardNavigationGestures = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func present() {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        if !didLoad {
            didLoad = true
            load()
        }
        startPolling()
    }

    private func load() {
        guard let url = URL(string: "https://www.icloud.com/") else { return }
        window?.subtitle = NSLocalizedString(
            "Enable “Keep me signed in” and “Trust this browser” to stay connected.",
            comment: "Login persistence tip"
        )
        webView.load(URLRequest(url: url))
    }

    private func startPolling() {
        guard pollTimer == nil else { return }
        let timer = Timer(
            timeInterval: 1,
            target: self,
            selector: #selector(poll),
            userInfo: nil,
            repeats: true
        )
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    @objc private func poll() {
        checkCookies()
    }

    private func checkCookies() {
        guard !isFinishing else { return }
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            Task { @MainActor in
                self?.handle(cookies)
            }
        }
    }

    private func handle(_ cookies: [HTTPCookie]) {
        guard !isFinishing, !isValidating else { return }

        let relevant = cookies.filter {
            $0.domain.lowercased().hasSuffix("icloud.com") && !$0.value.isEmpty
        }
        let names = Set(relevant.map(\.name))
        guard names.contains("X-APPLE-WEBAUTH-USER"),
              names.contains("X-APPLE-WEBAUTH-TOKEN")
        else {
            lastCandidateSignature = nil
            return
        }

        // The appleid/idmsa pages also use the iCloud domain for some cookies.
        // Only accept a session once the web view is back on iCloud itself and
        // the cookies have been stable for one poll, otherwise a provisional
        // token from the 2FA flow can be captured too early.
        guard let host = webView.url?.host?.lowercased(),
              host == "icloud.com" || host.hasSuffix(".icloud.com")
        else {
            lastCandidateSignature = nil
            return
        }

        let signature = relevant
            .filter {
                $0.name.hasPrefix("X-APPLE-WEBAUTH")
                    || $0.name == "X-APPLE-DS-WEB-SESSION-TOKEN"
            }
            .sorted { $0.name < $1.name }
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: ";")
        if signature != lastCandidateSignature {
            lastCandidateSignature = signature
            return
        }

        // Do not hammer Apple while the page is still finishing the redirect.
        if let lastValidationAt, Date().timeIntervalSince(lastValidationAt) < 3 {
            return
        }
        lastValidationAt = .now

        let session = Session(
            cookies: relevant.map(CookieData.init(cookie:)),
            authenticatedAt: .now
        )
        let store = sessionStore
        isValidating = true
        window?.subtitle = NSLocalizedString(
            "Confirming your session with Apple…",
            comment: "Login validation status"
        )

        Task { [weak self] in
            do {
                // Validate before storing anything: this rejects provisional
                // tokens and avoids the app reporting a successful sign-in and
                // then immediately asking for the password again.
                let validated = try await FindMyClient().validate(session)
                try store.save(validated)
                await MainActor.run {
                    guard let self else { return }
                    self.isValidating = false
                    self.window?.subtitle = ""
                    self.isFinishing = true
                    self.stopPolling()
                    self.onAuthenticated(validated)
                    self.close()
                }
            } catch FindMyError.noFindMeService {
                // The web session is valid, the account simply has Find My
                // disabled. Keep the session so the panel can explain why
                // there are no devices.
                do {
                    try store.save(session)
                    await MainActor.run {
                        guard let self else { return }
                        self.isValidating = false
                        self.window?.subtitle = ""
                        self.isFinishing = true
                        self.stopPolling()
                        self.onAuthenticated(session)
                        self.close()
                    }
                } catch {
                    await MainActor.run {
                        guard let self else { return }
                        self.isValidating = false
                        self.lastCandidateSignature = nil
                        self.showKeychainError(error)
                    }
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.isValidating = false
                    self.lastCandidateSignature = nil

                    if error is SessionStoreError {
                        self.showKeychainError(error)
                    } else {
                        self.window?.subtitle = NSLocalizedString(
                            "Still finishing sign-in. Complete the steps on this page.",
                            comment: "Login validation retry status"
                        )
                    }
                }
            }
        }
    }

    private func showKeychainError(_ error: Error) {
        stopPolling()
        let alert = NSAlert()
        alert.messageText = NSLocalizedString(
            "Could not save the session",
            comment: "Keychain error title"
        )
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        startPolling()
    }

    func windowWillClose(_ notification: Notification) {
        stopPolling()
        webView.stopLoading()
        onDismiss?()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        checkCookies()
    }
}

/// Clears WebKit's persistent on-disk store on explicit sign-out.
enum WebSessionCleaner {
    @MainActor
    static func clear(completion: (() -> Void)? = nil) {
        let store = WKWebsiteDataStore.default()
        store.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast
        ) {
            Task { @MainActor in
                completion?()
            }
        }
    }
}
