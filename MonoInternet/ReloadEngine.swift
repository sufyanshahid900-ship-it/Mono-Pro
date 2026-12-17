import AVFoundation
import Combine
import CoreLocation
import Foundation
import UIKit
import WebKit

/// Owns the browser page and keeps reloading it, with the same rules as the Android app:
/// green / yellow / red status, a new private page on every error, and switching
/// between the two URLs only when an error happens.
final class ReloadEngine: NSObject, ObservableObject, WKNavigationDelegate, CLLocationManagerDelegate {

    // The URLs are not hard-coded; they are decrypted from the Vault after unlock.
    private var urls: [String] = []

    enum Status { case idle, good, slow, error }

    @Published private(set) var running = false
    @Published private(set) var status: Status = .idle
    @Published private(set) var currentURL = ""
    @Published private(set) var progress: Double = 0
    @Published private(set) var webView: WKWebView?
    @Published private(set) var desktopMode: Bool = UserDefaults.standard.object(forKey: "desktop_mode") as? Bool ?? true

    private let slowAfter: TimeInterval = 3      // answered within 3 s = green, slower = yellow
    private let deadAfter: TimeInterval = 15     // no answer for 15 s = red
    private let newPageGap: TimeInterval = 2     // at most one new page every 2 s

    private var interval: TimeInterval = 2
    private var urlIndex = 0
    private var reloadTimer: Timer?
    private var watchTimer: Timer?
    private var loadStartedAt = Date()
    private var lastSuccessAt = Date()
    private var lastNewPageAt = Date.distantPast
    private var loadResponded = false
    private var loadFailed = false
    private var newPagePending = false
    private var pageVisible = true
    private var progressObservation: NSKeyValueObservation?

    private var lightRules: WKContentRuleList?   // app open: block scripts, video, audio
    private var strictRules: WKContentRuleList?  // app in background: also images, styles, fonts
    private var keepAlive: AVAudioPlayer?

    // Second background pillar (works on a free Apple ID): continuous low-accuracy
    // location updates. iOS keeps the app running to deliver them, which keeps the
    // reloading alive even if the audio session is interrupted. No special
    // entitlement is needed — only the "location" background mode + permission.
    private let locationManager = CLLocationManager()

    // In the background the WKWebView's content process is suspended by iOS, so the
    // page stops reloading even though the app itself is kept awake by the silent
    // audio. We keep the reloading going with URLSession instead, which runs inside
    // the app's own (awake) process.
    private var bgTask: URLSessionDataTask?
    private lazy var fetchSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral          // nothing cached/stored (incognito)
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.urlCache = nil
        c.timeoutIntervalForRequest = deadAfter
        c.timeoutIntervalForResource = deadAfter
        return URLSession(configuration: c)
    }()

    // Desktop browser identity (desktop Safari on a Mac).
    private let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
    private let mobileUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    /// Mobile / Desktop buttons: switch the page version and reload right away.
    func setDesktopMode(_ desktop: Bool) {
        guard desktopMode != desktop else { return }
        desktopMode = desktop
        UserDefaults.standard.set(desktop, forKey: "desktop_mode")
        guard running, let wv = webView else { return }
        wv.customUserAgent = desktop ? desktopUserAgent : mobileUserAgent
        beginLoad()
        wv.load(URLRequest(url: URL(string: currentURL)!))
    }

    override init() {
        super.init()
        compileRules()
    }

    // MARK: - Start / Stop

    func start(intervalSeconds: Int) {
        guard !running else { return }
        urls = Vault.shared.urls                    // decrypted config; empty if not unlocked
        guard !urls.isEmpty, let first = URL(string: urls[0]) else { return }
        interval = TimeInterval(max(1, min(100, intervalSeconds)))
        running = true
        status = .slow
        urlIndex = 0                               // every START begins with the first url
        currentURL = urls[0]
        lastSuccessAt = Date()
        createWebView()
        beginLoad()
        webView?.load(URLRequest(url: first))
        scheduleReloadTimer()
        watchTimer = makeTimer(every: 0.5) { [weak self] in self?.checkCurrentLoad() }
        UIApplication.shared.isIdleTimerDisabled = true   // keep the screen on while running
        startKeepAlive()
    }

    func stop() {
        running = false
        status = .idle
        reloadTimer?.invalidate(); reloadTimer = nil
        watchTimer?.invalidate(); watchTimer = nil
        bgTask?.cancel(); bgTask = nil
        closeWebView()
        UIApplication.shared.isIdleTimerDisabled = false
        stopKeepAlive()
    }

    func setPageVisible(_ visible: Bool) {
        let was = pageVisible
        pageVisible = visible
        applyRules()
        guard running, visible != was else { return }
        lastSuccessAt = Date()                      // fresh grace period on every switch
        if visible {
            bgTask?.cancel(); bgTask = nil          // foreground again: show the real page
            beginLoad()
            if let wv = webView { wv.load(URLRequest(url: URL(string: currentURL)!)) }
        } else {
            performBackgroundFetch()                // background: keep reloading via URLSession
        }
    }

    // MARK: - Timers

    private func makeTimer(every seconds: TimeInterval, _ block: @escaping () -> Void) -> Timer {
        let t = Timer(timeInterval: seconds, repeats: true) { _ in block() }
        RunLoop.main.add(t, forMode: .common)
        return t
    }

    private func scheduleReloadTimer() {
        reloadTimer?.invalidate()
        reloadTimer = makeTimer(every: interval) { [weak self] in self?.reloadTick() }
    }

    private func reloadTick() {
        guard running else { return }
        // In the background use URLSession; on screen use the real WKWebView.
        guard pageVisible else { performBackgroundFetch(); return }
        checkCurrentLoad()
        guard let wv = webView else { return }
        beginLoad()
        if wv.url?.absoluteString == currentURL {
            wv.reload()
        } else {
            wv.load(URLRequest(url: URL(string: currentURL)!))
        }
    }

    // MARK: - Background reloading (URLSession)

    /// Fetches the current url over the network while the app is in the background.
    /// Drives the same green / yellow / red status and the same "switch url on error"
    /// rule as the on-screen page does.
    private func performBackgroundFetch() {
        guard running, !pageVisible, let url = URL(string: currentURL) else { return }
        loadStartedAt = Date()
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.setValue(desktopMode ? desktopUserAgent : mobileUserAgent, forHTTPHeaderField: "User-Agent")
        bgTask?.cancel()
        bgTask = fetchSession.dataTask(with: req) { [weak self] _, response, error in
            DispatchQueue.main.async {
                guard let self = self, self.running, !self.pageVisible else { return }
                let now = Date()
                if let e = error as NSError?,
                   !(e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled) {
                    self.backgroundFailed()
                } else if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                    self.backgroundFailed()
                } else {
                    self.lastSuccessAt = now
                    self.status = now.timeIntervalSince(self.loadStartedAt) <= self.slowAfter ? .good : .slow
                }
            }
        }
        bgTask?.resume()
    }

    /// Background error: go red and switch to the OTHER url, same as the page does.
    private func backgroundFailed() {
        status = .error
        lastNewPageAt = Date()
        lastSuccessAt = Date()
        urlIndex = (urlIndex + 1) % urls.count
        currentURL = urls[urlIndex]           // next tick fetches the other url
    }

    // MARK: - Status

    private func beginLoad() {
        loadStartedAt = Date()
        loadResponded = false
        loadFailed = false
    }

    private func checkCurrentLoad() {
        guard pageVisible else { return }           // background status is driven by URLSession
        guard running, !loadResponded, !loadFailed else { return }
        let now = Date()
        if now.timeIntervalSince(lastSuccessAt) >= deadAfter {
            status = .error
            loadFailed = true
            openNewPage()                          // page not loading: open a new page
        } else if now.timeIntervalSince(loadStartedAt) >= slowAfter, status != .error {
            status = .slow
        }
    }

    private func onResponded() {
        guard !loadResponded, !loadFailed else { return }
        loadResponded = true
        let now = Date()
        lastSuccessAt = now
        status = now.timeIntervalSince(loadStartedAt) <= slowAfter ? .good : .slow
    }

    private func onFailed() {
        guard !loadFailed else { return }
        loadFailed = true
        status = .error
        openNewPage()                              // error: open a new page
    }

    // MARK: - Pages

    /// A fresh private (incognito) page: nothing is stored on the phone.
    private func createWebView() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()                     // incognito
        config.defaultWebpagePreferences.preferredContentMode = desktopMode ? .desktop : .mobile
        if #available(iOS 14.0, *) {
            config.defaultWebpagePreferences.allowsContentJavaScript = false // data saver
        }
        config.allowsInlineMediaPlayback = false
        config.mediaTypesRequiringUserActionForPlayback = .all

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = desktopMode ? desktopUserAgent : mobileUserAgent
        wv.navigationDelegate = self
        wv.allowsLinkPreview = false
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        progressObservation = wv.observe(\.estimatedProgress, options: [.new]) { [weak self] v, _ in
            DispatchQueue.main.async { self?.progress = v.estimatedProgress }
        }
        webView = wv
        applyRules()
    }

    /// Closes the page; its private data disappears with it.
    private func closeWebView() {
        progressObservation = nil
        if let wv = webView {
            wv.stopLoading()
            wv.navigationDelegate = nil
            wv.removeFromSuperview()
        }
        webView = nil
        progress = 0
    }

    /// On every error: close the page, open a new private page with the OTHER url,
    /// and keep reloading that url until the next error.
    private func openNewPage() {
        guard running, !newPagePending else { return }
        let wait = lastNewPageAt.addingTimeInterval(newPageGap).timeIntervalSinceNow
        if wait > 0 {
            newPagePending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                self?.newPagePending = false
                self?.openNewPage()
            }
            return
        }
        lastNewPageAt = Date()
        lastSuccessAt = Date()                     // give the new page time to answer
        urlIndex = (urlIndex + 1) % urls.count
        currentURL = urls[urlIndex]
        closeWebView()
        createWebView()
        beginLoad()
        webView?.load(URLRequest(url: URL(string: currentURL)!))
        scheduleReloadTimer()                      // restart the reload timing on the new page
    }

    // MARK: - Data saver

    private func compileRules() {
        let light = """
        [{"trigger":{"url-filter":".*","resource-type":["script","media","popup","raw","svg-document"]},"action":{"type":"block"}}]
        """
        let strict = """
        [{"trigger":{"url-filter":".*","resource-type":["script","media","popup","raw","svg-document","image","style-sheet","font"]},"action":{"type":"block"}}]
        """
        let store = WKContentRuleListStore.default()
        store?.compileContentRuleList(forIdentifier: "mono-light", encodedContentRuleList: light) { [weak self] list, _ in
            DispatchQueue.main.async { self?.lightRules = list; self?.applyRules() }
        }
        store?.compileContentRuleList(forIdentifier: "mono-strict", encodedContentRuleList: strict) { [weak self] list, _ in
            DispatchQueue.main.async { self?.strictRules = list; self?.applyRules() }
        }
    }

    private func applyRules() {
        guard let ucc = webView?.configuration.userContentController else { return }
        ucc.removeAllContentRuleLists()
        if let rules = pageVisible ? lightRules : strictRules { ucc.add(rules) }
    }

    // MARK: - Background keep-alive

    /// iOS pauses apps soon after they are minimized. Playing silent audio in a loop
    /// keeps the app awake so the reloading can continue (works for apps installed
    /// outside the App Store; not guaranteed on every iOS version).
    private func startKeepAlive() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            let player = try AVAudioPlayer(data: Self.silentWav())
            player.numberOfLoops = -1
            player.volume = 0
            player.play()
            keepAlive = player
        } catch {
            keepAlive = nil
        }
        // If a call or another app interrupts the silent audio, resume it so the
        // app keeps its background time (otherwise reloading would stop).
        NotificationCenter.default.removeObserver(self, name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(audioInterrupted(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)
        startLocationKeepAlive()
    }

    /// Continuous low-accuracy location updates keep the app alive in the background
    /// on a free Apple ID. We never read the location — it is only a keep-alive.
    private func startLocationKeepAlive() {
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyThreeKilometers   // low accuracy = less battery
        locationManager.distanceFilter = kCLDistanceFilterNone
        locationManager.pausesLocationUpdatesAutomatically = false
        // Ask for permission; background updates are enabled once we are authorized.
        let status = locationManager.authorizationStatus
        if status == .notDetermined {
            locationManager.requestAlwaysAuthorization()
        } else {
            beginLocationUpdates()
        }
    }

    private func beginLocationUpdates() {
        let status = locationManager.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        locationManager.allowsBackgroundLocationUpdates = true     // needs the "location" background mode
        if #available(iOS 11.0, *) { locationManager.showsBackgroundLocationIndicator = true }
        locationManager.startUpdatingLocation()
    }

    private func stopLocationKeepAlive() {
        locationManager.stopUpdatingLocation()
        locationManager.allowsBackgroundLocationUpdates = false
    }

    // CLLocationManagerDelegate
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if running { beginLocationUpdates() }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) { /* keep-alive only */ }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { /* ignored */ }

    @objc private func audioInterrupted(_ note: Notification) {
        guard running,
              let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        keepAlive?.play()
    }

    private func stopKeepAlive() {
        NotificationCenter.default.removeObserver(self, name: AVAudioSession.interruptionNotification, object: nil)
        keepAlive?.stop()
        keepAlive = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        stopLocationKeepAlive()
    }

    /// One second of silence as a WAV file (8 kHz, 16-bit, mono).
    private static func silentWav() -> Data {
        let sampleRate: UInt32 = 8000
        let samples = Data(count: Int(sampleRate) * 2)
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(36 + UInt32(samples.count))
        d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1)
        u32(sampleRate); u32(sampleRate * 2); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(samples.count))
        d.append(samples)
        return d
    }

    // MARK: - WKNavigationDelegate

    /// Keep the mini browser on this page: taps on links are ignored.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.navigationType == .linkActivated ? .cancel : .allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if webView === self.webView, navigationResponse.isForMainFrame,
           let http = navigationResponse.response as? HTTPURLResponse, http.statusCode >= 400 {
            onFailed()
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        if loadResponded || loadFailed { beginLoad() }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        onResponded()                              // server answered
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        onResponded()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handle(error, in: webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handle(error, in: webView)
    }

    private func handle(_ error: Error, in webView: WKWebView) {
        guard webView === self.webView else { return }
        let e = error as NSError
        // A load cut short by our own reload, or a cancelled link, is not a connection error.
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
        if e.domain == "WebKitErrorDomain" && e.code == 102 { return } // frame load interrupted
        onFailed()
    }

    /// The browser engine was closed by iOS: open a new page.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        status = .error
        loadFailed = true
        openNewPage()
    }
}
