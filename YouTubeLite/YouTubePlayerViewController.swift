import UIKit
import WebKit
import AVFoundation
import Darwin
import ObjectiveC

/// YouTube Lite'ın ana ekranı.
///
/// YouTube'un mobil sitesini (`m.youtube.com`) `WKWebView` içinde gösterir.
/// Arama, ana sayfa, abonelikler ve Google hesabıyla oturum açma bu ekrandadır;
/// oturum çerezleri `WKWebsiteDataStore.default()` ile kalıcıdır.
///
/// Oynatma tamamen YouTube sayfasının kendi web oynatıcısındadır. Uygulama
/// ayrı bir yerel oynatıcı, akış çözümleyici veya ses dili seçimi içermez.
/// iOS 12'de YouTube'un web oynatıcısının çalışabilmesi için WebKit'in Media
/// Source Extensions (MSE) desteği açılır; bu, IPTV Lite içindeki çalışan
/// YouTube ekranıyla aynı yapılandırmadır.
final class YouTubePlayerViewController: UIViewController,
                                         WKNavigationDelegate,
                                         WKUIDelegate,
                                         WKScriptMessageHandler {

    private let homeURL = URL(string: "https://m.youtube.com/")!
    private let lastPageKey = "YouTubeLite.lastPage"
    private let playbackMessageHandler = "ytLitePlayback"

    private let progressView = UIProgressView(progressViewStyle: .bar)
    private let toolbar = UIToolbar()
    private let errorView = UIView()
    private let errorLabel = makeLabel("YouTube sayfası yüklenemedi",
                                       size: 15, weight: .semibold)
    private let errorHint = makeLabel("Bağlantınızı kontrol edip yeniden deneyin.",
                                      size: 12, color: Theme.textSecondary)
    private let retryButton = UIButton(type: .system)

    private var backButton: UIBarButtonItem!
    private var forwardButton: UIBarButtonItem!
    private var reloadButton: UIBarButtonItem!
    private var progressObservation: NSKeyValueObservation?
    private var backObservation: NSKeyValueObservation?
    private var forwardObservation: NSKeyValueObservation?
    private var hasLoaded = false

    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var activationObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?
    private var isAudioInterrupted = false

    private lazy var messageProxy = WeakScriptMessageHandler(self)

    /// Safari gibi görünen bir UA: YouTube'un iOS 12'de çözebildiği H.264
    /// akışları sunmasına ve oturum açma akışının çalışmasına yardımcı olur.
    private let safariUserAgent = "Mozilla/5.0 (iPad; CPU OS 12_5 like Mac OS X) " +
        "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/12.1.2 Mobile/15E148 Safari/604.1"

    private lazy var webView: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.allowsAirPlayForMediaPlayback = true
        if #available(iOS 10.0, *) {
            configuration.mediaTypesRequiringUserActionForPlayback = []
        }
        configuration.preferences.javaScriptEnabled = true
        self.enableMediaSource(in: configuration.preferences)
        configuration.websiteDataStore = .default()
        configuration.userContentController.add(messageProxy, name: playbackMessageHandler)
        configuration.userContentController.addUserScript(
            WKUserScript(source: playbackBridgeScript,
                         injectionTime: .atDocumentStart,
                         forMainFrameOnly: false))

        // Eski YouTube yapıları oynatıcıyı bazen sessiz başlatır. Kullanıcı
        // bilerek duraklatmadıkça/sessize almadıkça görünen oynatıcının sesini
        // açık tut.
        let audioScript = """
        (function(){
          function forceAudio(){
            var media = document.querySelectorAll('video,audio');
            for (var i = 0; i < media.length; i++) {
              try {
                var m = media[i];
                if (!m.paused && m.offsetWidth > 200 && !window.__ytUserPaused && !window.__ytUserMuted) {
                  if (m.muted) { m.muted = false; }
                  if (m.volume < 0.05) { m.volume = 1; }
                }
              } catch (e) {}
            }
          }
          if (!window.__ytAudioTimer) {
            window.__ytAudioTimer = setInterval(forceAudio, 1500);
          }
        })();
        """
        configuration.userContentController.addUserScript(
            WKUserScript(source: audioScript,
                         injectionTime: .atDocumentEnd,
                         forMainFrameOnly: false))

        let web = WKWebView(frame: .zero, configuration: configuration)
        web.customUserAgent = safariUserAgent
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.isOpaque = false
        web.backgroundColor = Theme.background
        web.scrollView.backgroundColor = Theme.background
        web.translatesAutoresizingMaskIntoConstraints = false
        return web
    }()

    /// HTML5 oynatma olaylarını yerel tarafa köprüler. `play` ses oturumunu
    /// etkinleştirir; `__ytUserPaused` kullanıcının bilinçli duraklatmasını
    /// hatırlar ve uygulama arka plana geçtiğinde WebKit'in kendi kendine
    /// duraklattığı oynatmayı güvenle devam ettirir.
    private let playbackBridgeScript = """
    (function(){
      if (window.__ytPlaybackBridge) { return; }
      window.__ytPlaybackBridge = true;
      window.__ytUserPaused = false;
      window.__ytUserMuted = false;
      function isMainMedia(el){
        try {
          if (!el || (el.tagName !== 'VIDEO' && el.tagName !== 'AUDIO')) { return false; }
          return el.offsetWidth > 200;
        } catch (e) { return false; }
      }
      document.addEventListener('play', function(e){
        if (!isMainMedia(e.target)) { return; }
        window.__ytUserPaused = false;
        if (!window.__ytUserMuted) {
          try {
            if (e.target.muted) { e.target.muted = false; }
            if (e.target.volume < 0.05) { e.target.volume = 1; }
          } catch (err) {}
        }
        try { window.webkit.messageHandlers.ytLitePlayback.postMessage('play'); } catch (e) {}
      }, true);
      document.addEventListener('pause', function(e){
        if (!isMainMedia(e.target)) { return; }
        if (!document.hidden) { window.__ytUserPaused = true; }
      }, true);
      document.addEventListener('volumechange', function(e){
        if (!isMainMedia(e.target)) { return; }
        window.__ytUserMuted = !!e.target.muted;
      }, true);
      window.__ytResumePlayback = function(){
        if (window.__ytUserPaused) { return; }
        var best = null;
        var list = document.querySelectorAll('video');
        for (var i = 0; i < list.length; i++) {
          var v = list[i];
          if (!best || v.offsetWidth > best.offsetWidth) { best = v; }
        }
        if (!best || !best.paused) { return; }
        var result = best.play();
        if (result && result.catch) { result.catch(function(){}); }
      };
      document.addEventListener('visibilitychange', function(){
        if (!document.hidden) { return; }
        setTimeout(window.__ytResumePlayback, 250);
      });
    })();
    """

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        title = "YouTube"
        navigationItem.largeTitleDisplayMode = .never

        progressView.progressTintColor = Theme.accent
        progressView.trackTintColor = Theme.panel
        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.isHidden = true

        view.addSubview(webView)
        view.addSubview(progressView)
        setupToolbar()
        setupErrorView()
        layoutContent()
        observeWebView()
        observeAudioSession()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        activateAudioSession()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        activateAudioSession()
        resumeBackgroundPlayback()
        guard !hasLoaded else { return }
        hasLoaded = true
        loadInitialPage()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Paylaşım sayfası gibi bir şey sunulmadıysa ve uygulama arka plana
        // geçtiyse WebKit oynatmayı duraklatabilir; devam ettir.
        guard presentedViewController == nil else { return }
        resumeBackgroundPlayback()
    }

    deinit {
        progressObservation?.invalidate()
        backObservation?.invalidate()
        forwardObservation?.invalidate()
        [interruptionObserver, routeChangeObserver,
         activationObserver, backgroundObserver].forEach {
            if let observer = $0 {
                NotificationCenter.default.removeObserver(observer)
            }
        }
        if isViewLoaded {
            webView.configuration.userContentController
                .removeScriptMessageHandler(forName: playbackMessageHandler)
            webView.navigationDelegate = nil
            webView.uiDelegate = nil
            webView.stopLoading()
        }
    }

    // MARK: - Setup

    private func layoutContent() {
        NSLayoutConstraint.activate([
            progressView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            progressView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 2),

            webView.topAnchor.constraint(equalTo: progressView.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: toolbar.topAnchor),

            toolbar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            toolbar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: 44)
        ])
    }

    private func setupToolbar() {
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        toolbar.isTranslucent = false
        toolbar.barTintColor = Theme.panel
        toolbar.tintColor = Theme.text

        backButton = UIBarButtonItem(title: "‹", style: .plain,
                                     target: self, action: #selector(goBack))
        forwardButton = UIBarButtonItem(title: "›", style: .plain,
                                        target: self, action: #selector(goForward))
        reloadButton = UIBarButtonItem(barButtonSystemItem: .refresh,
                                       target: self, action: #selector(reload))

        let homeButton = UIBarButtonItem(title: "Ana Sayfa", style: .plain,
                                         target: self, action: #selector(loadHome))
        let shareButton = UIBarButtonItem(barButtonSystemItem: .action,
                                          target: self, action: #selector(share))
        let flexible = UIBarButtonItem(barButtonSystemItem: .flexibleSpace,
                                       target: nil, action: nil)
        let fixed = UIBarButtonItem(barButtonSystemItem: .fixedSpace,
                                    target: nil, action: nil)
        fixed.width = 12

        toolbar.items = [backButton, fixed, forwardButton, flexible,
                         homeButton, flexible, reloadButton, fixed, shareButton]
        view.addSubview(toolbar)
        updateNavigationButtons()
    }

    private func setupErrorView() {
        errorView.translatesAutoresizingMaskIntoConstraints = false
        errorView.backgroundColor = Theme.background
        errorView.isHidden = true
        view.addSubview(errorView)

        errorLabel.textAlignment = .center
        errorLabel.numberOfLines = 0
        errorHint.textAlignment = .center
        errorHint.numberOfLines = 0

        retryButton.setTitle("Yeniden dene", for: .normal)
        retryButton.setTitleColor(Theme.background, for: .normal)
        retryButton.titleLabel?.font = Theme.font(15, weight: .semibold)
        retryButton.backgroundColor = Theme.accent
        retryButton.layer.cornerRadius = 10
        retryButton.contentEdgeInsets = UIEdgeInsets(top: 10, left: 18, bottom: 10, right: 18)
        retryButton.addTarget(self, action: #selector(loadHome), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [errorLabel, errorHint, retryButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        errorView.addSubview(stack)

        NSLayoutConstraint.activate([
            errorView.topAnchor.constraint(equalTo: progressView.bottomAnchor),
            errorView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            errorView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            errorView.bottomAnchor.constraint(equalTo: toolbar.topAnchor),

            stack.centerXAnchor.constraint(equalTo: errorView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: errorView.centerYAnchor, constant: -20),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: errorView.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: errorView.trailingAnchor, constant: -24)
        ])
    }

    private func observeWebView() {
        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) {
            [weak self] web, _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                let progress = Float(web.estimatedProgress)
                self.progressView.setProgress(progress, animated: true)
                self.progressView.isHidden = progress >= 1.0 || progress <= 0.01
            }
        }
        backObservation = webView.observe(\.canGoBack, options: [.new]) { [weak self] web, _ in
            DispatchQueue.main.async { self?.backButton?.isEnabled = web.canGoBack }
        }
        forwardObservation = webView.observe(\.canGoForward, options: [.new]) { [weak self] web, _ in
            DispatchQueue.main.async { self?.forwardButton?.isEnabled = web.canGoForward }
        }
    }

    private func loadInitialPage() {
        // Son YouTube sayfasını hatırla; yalnızca geçerli bir YouTube adresi
        // geri yüklenir, aksi halde ana sayfa açılır.
        if let saved = UserDefaults.standard.string(forKey: lastPageKey),
           let url = URL(string: saved),
           let host = url.host?.lowercased(),
           host == "youtube.com" || host.hasSuffix(".youtube.com") {
            errorView.isHidden = true
            webView.load(URLRequest(url: url))
        } else {
            loadHome()
        }
    }

    // MARK: - Audio session

    /// WKWebView medyası uygulamanın ses oturumunu kullanır. `.playback`
    /// kategorisi olmadan iPad'in sessiz anahtarı YouTube'u tamamen susturur.
    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }

    private func observeAudioSession() {
        guard interruptionObserver == nil else { return }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main) { [weak self] note in
                guard let self = self,
                      let info = note.userInfo,
                      let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                switch type {
                case .began:
                    // Telefon görüşmesi, FaceTime, Siri veya interkom YouTube'u
                    // hemen susturmalı ve görüşme sırasında arka planda kendi
                    // kendine devam etmesini engellemeli.
                    self.isAudioInterrupted = true
                    self.pausePlayback()
                case .ended:
                    self.isAudioInterrupted = false
                    self.activateAudioSession()
                @unknown default:
                    break
                }
            }
        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main) { [weak self] note in
                guard let info = note.userInfo,
                      let raw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
                      reason == .oldDeviceUnavailable else { return }
                self?.pausePlayback()
            }
        activationObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main) { [weak self] _ in
                self?.activateAudioSession()
            }
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main) { [weak self] _ in
                guard let self = self, !self.isAudioInterrupted else { return }
                self.resumeBackgroundPlayback()
            }
    }

    // MARK: - Media source

    /// YouTube, dublaj/ses parçalarını yalnızca uyarlanabilir akış (Media Source
    /// Extensions) ile sunar. WebKit, WKWebView'de MSE'yi iOS'ta varsayılan
    /// olarak kapalı tutar; bu durumda mobil sayfa tek bir aşamalı akışa düşer.
    /// Web view oluşturulmadan önce bu özel tercihi açmak, YouTube'un Safari'de
    /// kullandığı akışları kullanmasını sağlar ve iOS 12'de oynatmayı çalıştırır.
    /// Sembol bazı sürümlerde bulunmadığından hem C hem Objective-C yolu korunur.
    private func enableMediaSource(in preferences: WKPreferences) {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 15 else { return }

        typealias CSetter = @convention(c) (UnsafeRawPointer, Bool) -> Void
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2)
        if let symbol = dlsym(defaultHandle, "WKPreferencesSetMediaSourceEnabled") {
            let setter = unsafeBitCast(symbol, to: CSetter.self)
            setter(Unmanaged.passUnretained(preferences).toOpaque(), true)
            return
        }

        let selector = NSSelectorFromString("_setMediaSourceEnabled:")
        guard let method = class_getInstanceMethod(WKPreferences.self, selector) else { return }
        typealias ObjCSetter = @convention(c) (UnsafeRawPointer, Selector, Bool) -> Void
        let implementation = unsafeBitCast(method_getImplementation(method), to: ObjCSetter.self)
        implementation(Unmanaged.passUnretained(preferences).toOpaque(), selector, true)
    }

    // MARK: - Actions

    @objc private func loadHome() {
        errorView.isHidden = true
        webView.load(URLRequest(url: homeURL))
    }

    @objc private func goBack() {
        guard webView.canGoBack else { return }
        webView.goBack()
    }

    @objc private func goForward() {
        guard webView.canGoForward else { return }
        webView.goForward()
    }

    @objc private func reload() {
        errorView.isHidden = true
        if webView.isLoading {
            webView.stopLoading()
        } else if webView.url == nil {
            loadHome()
        } else {
            webView.reload()
        }
    }

    @objc private func share() {
        guard let url = webView.url else { return }
        let activity = UIActivityViewController(activityItems: [url],
                                                applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.barButtonItem = toolbar.items?.last
        }
        present(activity, animated: true, completion: nil)
    }

    private func updateNavigationButtons() {
        backButton?.isEnabled = webView.canGoBack
        forwardButton?.isEnabled = webView.canGoForward
        reloadButton = UIBarButtonItem(barButtonSystemItem: webView.isLoading ? .stop : .refresh,
                                       target: self,
                                       action: #selector(reload))
        guard var items = toolbar.items, items.count >= 9 else { return }
        items[6] = reloadButton
        toolbar.items = items
    }

    // MARK: - Playback helpers

    /// YouTube duraklatılırken web oynatıcıyı sustur ve kullanıcının bilinçli
    /// duraklatmasını işaretle ki arka planda kendi kendine devam etmesin.
    private func pausePlayback() {
        guard isViewLoaded, webView.url != nil else { return }
        let script = """
        window.__ytUserPaused = true;
        document.querySelectorAll('video,audio').forEach(function(e){
          try { e.pause(); } catch (_) {}
        });
        """
        webView.evaluateJavaScript(script, completionHandler: nil)
        if #available(iOS 15.0, *) {
            webView.pauseAllMediaPlayback(completionHandler: nil)
        }
    }

    /// WebKit'in kendi kendine duraklattığı oynatmayı devam ettirir. Kullanıcı
    /// YouTube arayüzünden duraklattıysa `__ytUserPaused` bunu korur.
    private func resumeBackgroundPlayback() {
        guard isViewLoaded, webView.url != nil else { return }
        activateAudioSession()
        webView.evaluateJavaScript("window.__ytResumePlayback && window.__ytResumePlayback();",
                                   completionHandler: nil)
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == playbackMessageHandler,
              let event = message.body as? String, event == "play" else { return }
        activateAudioSession()
    }
}

// MARK: - WKNavigationDelegate / WKUIDelegate

extension YouTubePlayerViewController {

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "http" || scheme == "https" {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
            return
        }

        decisionHandler(.cancel)
        if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        errorView.isHidden = true
        progressView.isHidden = false
        progressView.setProgress(0, animated: false)
        updateNavigationButtons()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        progressView.isHidden = true
        updateNavigationButtons()
        if let url = webView.url,
           let host = url.host?.lowercased(),
           host == "youtube.com" || host.hasSuffix(".youtube.com") {
            UserDefaults.standard.set(url.absoluteString, forKey: lastPageKey)
        }
    }

    func webView(_ webView: WKWebView,
                 didFail navigation: WKNavigation!,
                 withError error: Error) {
        handleWebError(error)
    }

    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        handleWebError(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil,
           let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            webView.load(navigationAction.request)
        }
        return nil
    }

    private func handleWebError(_ error: Error) {
        let code = (error as NSError).code
        if code == NSURLErrorCancelled { return }
        progressView.isHidden = true
        errorLabel.text = "YouTube sayfası yüklenemedi"
        errorHint.text = error.localizedDescription
        errorView.isHidden = false
        updateNavigationButtons()
    }
}

/// `WKUserContentController` mesaj işleyicisini güçlü tutar. Bu sarmalayıcı
/// zayıf referans tutarak view controller ile web view arasında döngüyü önler.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var delegate: WKScriptMessageHandler?

    init(_ delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}
