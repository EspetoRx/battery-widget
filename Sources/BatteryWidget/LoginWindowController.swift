import AppKit
import BatteryWidgetCore
import WebKit

@MainActor
final class LoginWindowController: NSWindowController, WKNavigationDelegate, NSWindowDelegate {
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Safari/605.1.15"

    private let webView: WKWebView
    private let sessionStore: SessionStore
    private let onAuthenticated: @MainActor (Session) -> Void
    private var pollTimer: Timer?
    private var isFinishing = false
    private var didLoad = false

    var onDismiss: (@MainActor () -> Void)?

    init(sessionStore: SessionStore, onAuthenticated: @escaping @MainActor (Session) -> Void) {
        self.sessionStore = sessionStore
        self.onAuthenticated = onAuthenticated

        let configuration = WKWebViewConfiguration()
        // The session lives in the Keychain, so the web view itself does not
        // need to persist bearer tokens on disk.
        configuration.websiteDataStore = .nonPersistent()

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
        webView.customUserAgent = Self.userAgent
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
        guard !isFinishing else { return }

        let relevant = cookies.filter {
            $0.domain.lowercased().hasSuffix("icloud.com") && !$0.value.isEmpty
        }
        let names = Set(relevant.map(\.name))
        guard names.contains("X-APPLE-WEBAUTH-USER"),
              names.contains("X-APPLE-WEBAUTH-TOKEN")
        else { return }

        isFinishing = true
        stopPolling()

        let session = Session(cookies: relevant.map(CookieData.init(cookie:)))
        do {
            try sessionStore.save(session)
        } catch {
            isFinishing = false
            startPolling()
            let alert = NSAlert()
            alert.messageText = NSLocalizedString(
                "Could not save the session",
                comment: "Keychain error title"
            )
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return
        }

        onAuthenticated(session)
        close()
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

/// Clears WebKit's on-disk store. Login itself uses a non-persistent store, but
/// earlier builds or other flows may have left data behind.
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
