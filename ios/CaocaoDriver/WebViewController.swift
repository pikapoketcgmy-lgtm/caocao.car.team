import CoreLocation
import UIKit
import WebKit

/// The whole screen is one web view showing the Caocao Car Team website: the same link everyone uses.
///
/// The page can ask this app for the one thing a web page cannot do by itself: keep sharing the driver's
/// position during a ride while the phone is locked or another app is in front. That work is done by `RideSharer`.
/// What the page can ask for is listed in `PageBridge.js`.
final class WebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    /// The company's own address. (The website's first address, at GitHub, now only sends visitors on to this one.)
    static let siteHost = "caocaocarteam.com"
    static let site = "https://" + siteHost + "/"
    static let background = UIColor(red: 14.0 / 255.0, green: 14.0 / 255.0, blue: 16.0 / 255.0, alpha: 1)

    private static let statusQuestion = "caocao-native:status"
    private static let pushQuestion = "caocao-native:push"
    private static let plain = Locale(identifier: "en_US_POSIX")

    private var web: WKWebView?
    private let sharer = RideSharer.shared
    private var offline = false             // the "can't reach the website" page is showing
    private var mustReload = false          // the page was lost while the app was out of sight
    private var wakeAsked = false           // the page has been asked for a fresh login and has not answered yet
    private var wakeAskedAt: Double = 0

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return .lightContent
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        return .portrait
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = WebViewController.background

        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = WKWebsiteDataStore.default()       // the website keeps the login here, from one day to the next
        setup.allowsInlineMediaPlayback = true
        setup.applicationNameForUserAgent = "Mobile/15E148 CaocaoDriver/1"
        if let file = Bundle.main.url(forResource: "PageBridge", withExtension: "js"), let script = try? String(contentsOf: file, encoding: .utf8) {
            setup.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        } else {
            Log.note("the page helper is missing from the app")
        }
        #if DEBUG
        // App Store screenshots only: made-up people and rides, put in front of the page's own code (see ios/shots)
        if let path = ProcessInfo.processInfo.environment["CAOCAO_DEMO_JS"], let demo = try? String(contentsOfFile: path, encoding: .utf8) {
            setup.userContentController.addUserScript(WKUserScript(source: demo, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        #endif
        setup.userContentController.add(self, name: "caocao")

        let w = WKWebView(frame: .zero, configuration: setup)
        w.navigationDelegate = self
        w.uiDelegate = self
        w.isOpaque = false
        w.backgroundColor = WebViewController.background
        w.scrollView.backgroundColor = WebViewController.background
        w.scrollView.bounces = false
        w.scrollView.contentInsetAdjustmentBehavior = .never
        w.allowsLinkPreview = false
        w.allowsBackForwardNavigationGestures = false
        w.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(w)
        // keep clear of the clock at the top and the home bar at the bottom
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            w.topAnchor.constraint(equalTo: safe.topAnchor),
            w.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            w.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            w.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        web = w

        sharer.pageFix = { [weak self] position in
            self?.tellPage(position)
        }
        sharer.pageAllowed = { [weak self] in
            self?.run("window.__caocaoGeo&&window.__caocaoGeo.allowed()")
        }
        sharer.pageRefused = { [weak self] in
            self?.run("window.__caocaoGeo&&window.__caocaoGeo.refuse()")
        }
        sharer.needLogin = { [weak self] in
            self?.wakePage()
        }

        PushAlerts.shared.changed = { [weak self] in
            self?.run("typeof window.caocaoNativePush==='function'&&window.caocaoNativePush()")
        }

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(becameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(wentToBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)

        #if DEBUG
        if #available(iOS 16.4, *) { w.isInspectable = true }
        startTestHook()
        #endif

        openSite()
    }

    private func openSite() {
        guard let url = URL(string: WebViewController.site) else { return }
        web?.load(URLRequest(url: url))
    }

    private func run(_ js: String) {
        web?.evaluateJavaScript(js, completionHandler: nil)
    }

    // MARK: - In front, out of sight

    @objc private func becameActive() {
        sharer.cameToFront()
        PushAlerts.shared.look()
        PushAlerts.shared.clear()
        if mustReload || (web?.url == nil && !offline) {
            mustReload = false
            openSite()
            return
        }
        if let position = sharer.current { tellPage(position) }
        if sharer.running { wakePage() }
    }

    @objc private func wentToBackground() {
        sharer.movedToBackground()
    }

    // MARK: - Which pages may be shown

    /// The website's name, with or without "www". Nothing else: not a longer name that merely ends or starts the same.
    private static func isSiteHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return host == siteHost || host == "www." + siteHost
    }

    private static func isSite(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", isSiteHost(url.host) else { return false }
        if let port = url.port, port != 443 { return false }
        return true
    }

    private static func isSiteOrigin(_ origin: WKSecurityOrigin) -> Bool {
        return origin.`protocol`.lowercased() == "https" && isSiteHost(origin.host)
    }

    /// Any other link (Google's map terms, for example) opens in the phone's browser.
    private func openOutside(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), ["https", "http", "tel", "mailto"].contains(scheme) else { return }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    @objc(webView:decidePolicyForNavigationAction:decisionHandler:)
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        guard let frame = navigationAction.targetFrame else {
            // a link that wants a new window: there is only this one
            if WebViewController.isSite(url) { webView.load(navigationAction.request) } else { openOutside(url) }
            decisionHandler(.cancel)
            return
        }
        if !frame.isMainFrame || WebViewController.isSite(url) || url.scheme?.lowercased() == "about" {
            decisionHandler(.allow)
            return
        }
        openOutside(url)
        decisionHandler(.cancel)
    }

    @objc(webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:)
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, !WebViewController.isSite(url) { openOutside(url) }
        return nil
    }

    @objc(webView:didCommitNavigation:)
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // a fresh page has asked for nothing yet: no GPS for the map until it does
        sharer.pageWantsPositions(false)
    }

    @objc(webView:didFinishNavigation:)
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let url = webView.url, WebViewController.isSite(url) {
            offline = false
            Log.note("the website is open")
        }
    }

    @objc(webView:didFailProvisionalNavigation:withError:)
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let e = error as NSError
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }     // another page was asked for instead
        if e.domain == "WebKitErrorDomain" && e.code == 102 { return }                  // a link this app sent to the phone's browser
        Log.note("the website did not open: \(e.code) \(e.localizedDescription)")
        showOffline()
    }

    @objc(webViewWebContentProcessDidTerminate:)
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // the iPhone closed the page to free memory: open it again instead of leaving a blank screen
        wakeAsked = false
        sharer.pageWantsPositions(false)
        if UIApplication.shared.applicationState == .background {
            Log.note("the page was closed by the phone; it will be opened again when the app is back on screen")
            mustReload = true
        } else {
            Log.note("the page was closed by the phone; opening it again")
            openSite()
        }
    }

    private func showOffline() {
        func safe(_ key: String) -> String {
            return NSLocalizedString(key, comment: "")
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
        let site = WebViewController.site
        let html = "<!doctype html><html><head><meta charset='utf-8'>"
            + "<meta name='viewport' content='width=device-width,initial-scale=1'>"
            + "<style>body{margin:0;min-height:100vh;display:flex;flex-direction:column;align-items:center;"
            + "justify-content:center;gap:14px;background:#0E0E10;color:#F3EEE2;font-family:-apple-system,sans-serif;"
            + "text-align:center;padding:24px;box-sizing:border-box}h1{font-size:20px;margin:0}"
            + "p{margin:0;color:#A09A8D}a{margin-top:10px;display:inline-block;background:#D4AF5A;color:#17120A;"
            + "font-weight:700;text-decoration:none;padding:14px 26px;border-radius:14px}</style></head><body>"
            + "<h1>" + safe("offline_title") + "</h1>"
            + "<p>" + safe("offline_text") + "</p>"
            + "<a href='" + site + "'>" + safe("offline_retry") + "</a>"
            // try again by itself when the connection comes back, and every few seconds while the phone says it is online
            + "<script>var go=function(){location.href='" + site + "'};addEventListener('online',go);"
            + "setInterval(function(){if(navigator.onLine)go()},8000)</script>"
            + "</body></html>"
        offline = true
        web?.loadHTMLString(html, baseURL: nil)
    }

    // MARK: - What the website can ask of this app

    @objc(userContentController:didReceiveScriptMessage:)
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "caocao", message.frameInfo.isMainFrame, WebViewController.isSiteOrigin(message.frameInfo.securityOrigin),
              let body = message.body as? [String: Any], let op = body["op"] as? String else { return }
        switch op {
        case "startRide":
            if let json = body["json"] as? String { startRide(json) }
        case "stopRide":
            sharer.stop()
        case "keepScreenOn":
            UIApplication.shared.isIdleTimerDisabled = (body["on"] as? Bool) ?? false
        case "pushAsk":
            PushAlerts.shared.ask()
        case "geo":
            sharer.pageWantsPositions((body["on"] as? Bool) ?? false)
        default:
            break
        }
    }

    /// The page asks how the sharing is going, or whether alerts are on, and waits for the answer.
    @objc(webView:runJavaScriptTextInputPanelWithPrompt:defaultText:initiatedByFrame:completionHandler:)
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable (String?) -> Void) {
        let ours = frame.isMainFrame && WebViewController.isSiteOrigin(frame.securityOrigin)
        if ours && prompt == WebViewController.statusQuestion {
            completionHandler(sharer.status())
        } else if ours && prompt == WebViewController.pushQuestion {
            completionHandler(PushAlerts.shared.status())
        } else {
            completionHandler(nil)
        }
    }

    /// Calls between driver and passenger: the company's own page may use the microphone. The iPhone still asks the
    /// driver once, for the app. No other page may, and no page gets live video.
    @objc(webView:requestMediaCapturePermissionForOrigin:initiatedByFrame:type:decisionHandler:)
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void) {
        let ok = type == .microphone && frame.isMainFrame && WebViewController.isSiteOrigin(origin)
        decisionHandler(ok ? .grant : .deny)
    }

    private static func fits(_ text: String, _ pattern: String) -> Bool {
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    private func startRide(_ json: String) {
        guard let data = json.data(using: .utf8),
              let any = try? JSONSerialization.jsonObject(with: data),
              let o = any as? [String: Any],
              let ride = o["ride"] as? String, let token = o["token"] as? String, let key = o["key"] as? String,
              WebViewController.fits(ride, "^[0-9a-fA-F-]{36}$"),
              WebViewController.fits(token, "^[A-Za-z0-9._~+/=-]{1,8192}$"),
              WebViewController.fits(key, "^[A-Za-z0-9._~+/=-]{1,512}$") else {
            Log.note("could not read the ride from the page")
            return
        }
        sharer.start(ride: ride, token: token, key: key)
    }

    /// Hand the page's map a new position.
    private func tellPage(_ l: CLLocation) {
        let plain = WebViewController.plain
        func number(_ value: Double, _ known: Bool, _ format: String) -> String {
            return known && value.isFinite ? String(format: format, locale: plain, value) : "null"
        }
        let js = "window.__caocaoGeo&&window.__caocaoGeo.fix("
            + String(format: "%.7f,%.7f,%.1f,", locale: plain, l.coordinate.latitude, l.coordinate.longitude, l.horizontalAccuracy)
            + number(l.altitude, l.verticalAccuracy > 0, "%.1f") + ","
            + number(l.verticalAccuracy, l.verticalAccuracy > 0, "%.1f") + ","
            + number(l.course, l.course >= 0, "%.1f") + ","
            + number(l.speed, l.speed >= 0, "%.2f") + ","
            + String(format: "%.0f", locale: plain, l.timestamp.timeIntervalSince1970 * 1000) + ")"
        run(js)
    }

    /// The login used for sharing has run out, or soon will: have the page hand over a fresh one.
    /// While the app is out of sight the page may be asleep, so only one question is left waiting at a time.
    private func wakePage() {
        guard let web = web else { return }
        let now = RideSharer.clock()
        if wakeAsked && (UIApplication.shared.applicationState == .background || now - wakeAskedAt < 5000) { return }
        wakeAsked = true
        wakeAskedAt = now
        let js = "var f = window.caocaoNativeWake; if (typeof f === 'function') { var r = f(); if (r && typeof r.then === 'function') { await r; } } return true;"
        web.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { [weak self] _ in
            self?.wakeAsked = false
        }
    }

    // MARK: - Test builds only

    #if DEBUG
    private func startTestHook() {
        TestHook.start(page: { [weak self] js, done in
            guard let web = self?.web else {
                done("NO SCREEN")
                return
            }
            web.evaluateJavaScript(js) { value, error in
                if let e = error as NSError? {
                    done("PAGE ERROR " + e.localizedDescription + " " + String(describing: e.userInfo["WKJavaScriptExceptionMessage"] ?? ""))
                } else if let text = value as? String {
                    done(text)
                } else if let other = value {
                    done(String(describing: other))
                } else {
                    done("undefined")
                }
            }
        }, app: { [weak self] question in
            guard let me = self else { return "NO SCREEN" }
            switch question {
            case "status":
                return me.sharer.status()
            case "state":
                switch UIApplication.shared.applicationState {
                case .active: return "active"
                case .inactive: return "inactive"
                case .background: return "background"
                @unknown default: return "unknown"
                }
            case "screen":
                return UIApplication.shared.isIdleTimerDisabled ? "kept on" : "may sleep"
            case "alerts":
                return PushAlerts.shared.testStatus
            case "gps":
                return me.sharer.gpsOn ? "on" : "off"
            default:
                return "UNKNOWN QUESTION"
            }
        })
    }
    #endif
}
