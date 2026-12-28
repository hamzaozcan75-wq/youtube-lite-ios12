import UIKit
import WebKit
import AVFoundation

/// YouTube Lite'ın ana ekranı.
///
/// YouTube'un mobil sitesini (`m.youtube.com`) `WKWebView` içinde gösterir.
/// Arama, ana sayfa, abonelikler ve Google hesabıyla oturum açma bu ekrandadır;
/// oturum çerezleri `WKWebsiteDataStore.default()` ile kalıcıdır.
///
/// Bir video bağlantısına tıklandığında video kimliği yakalanır ve oynatma
/// `YouTubeNativePlayerViewController`'a devredilir. Yerel oynatıcı InnerTube
/// adaptif akışlarını (ayrı H.264 video + AAC ses parçaları) kullanır; böylece
/// iOS 12'de ses parçası seçimi yapılabilir. Arka planda ses çalınmaz:
/// uygulama arka plana geçince medya duraklatılır ve ses oturumu kapatılır.
final class YouTubePlayerViewController: UIViewController,
                                         WKNavigationDelegate,
                                         WKUIDelegate,
                                         WKScriptMessageHandler {

    private let homeURL = URL(string: "https://m.youtube.com/")!
    private let lastPageKey = "YouTubeLite.lastPage"
    private let nativeMessageName = "youtubeLiteVideo"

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
    private var backgroundObserver: NSObjectProtocol?
    private var foregroundObserver: NSObjectProtocol?

    private var activePlayer: YouTubeNativePlayerViewController?
    private lazy var messageProxy = WeakScriptMessageHandler(self)

    /// Safari gibi görünen bir UA: YouTube'un H.264 akışları sunmasına ve
    /// oturum açma akışının çalışmasına yardımcı olur.
    private let safariUserAgent = "Mozilla/5.0 (iPad; CPU OS 12_5 like Mac OS X) " +
        "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/12.1.2 Mobile/15E148 Safari/604.1"

    /// Yalnızca video bağlantısı tıklamalarını yakalayıp yerel oynatıcıya
    /// iletir; sayfanın oynatıcısına veya oynatma davranışına müdahale etmez.
    private static let videoBridgeScript = #"""
    (function() {
      if (window.__ytLiteBridgeInstalled) { return; }
      window.__ytLiteBridgeInstalled = true;

      function parseVideo(url) {
        try {
          var u = new URL(url, location.href);
          var host = u.hostname.toLowerCase().replace(/^www\./, '').replace(/^m\./, '');
          if (host === 'youtu.be') {
            var seg = u.pathname.split('/').filter(Boolean)[0];
            if (seg) { return { id: seg, t: u.searchParams.get('t') || '' }; }
            return null;
          }
          if (host !== 'youtube.com') { return null; }
          if (u.pathname === '/watch') {
            var v = u.searchParams.get('v');
            if (v) { return { id: v, t: u.searchParams.get('t') || '' }; }
          }
          var m = u.pathname.match(/^\/shorts\/([^\/?#]+)/);
          if (m) { return { id: m[1], t: u.searchParams.get('t') || '' }; }
        } catch (e) {}
        return null;
      }

      function post(info) {
        if (!info || !/^[A-Za-z0-9_-]{11}$/.test(info.id || '')) { return false; }
        try {
          window.webkit.messageHandlers.youtubeLiteVideo.postMessage({
            id: info.id,
            t: info.t || ''
          });
          return true;
        } catch (e) {
          return false;
        }
      }

      document.addEventListener('click', function(ev) {
        if (ev.defaultPrevented) { return; }
        var el = ev.target;
        if (el && el.nodeType === 3) { el = el.parentElement; }
        var a = (el && el.closest) ? el.closest('a[href]') : null;
        if (!a) { return; }
        if (ev.metaKey || ev.ctrlKey || ev.shiftKey || ev.altKey || ev.button !== 0) { return; }
        var info = parseVideo(a.href);
        if (!info) { return; }
        if (post(info)) {
          ev.preventDefault();
          ev.stopPropagation();
        }
      }, true);

      function checkLocation() {
        if (location.pathname !== '/watch' && location.pathname.indexOf('/shorts/') !== 0) {
          return;
        }
        if (window.__ytLiteLastPosted === location.href) { return; }
        var info = parseVideo(location.href);
        if (info && post(info)) {
          window.__ytLiteLastPosted = location.href;
        }
      }

      var originalPushState = history.pushState;
      history.pushState = function() {
        var result = originalPushState.apply(history, arguments);
        setTimeout(checkLocation, 0);
        return result;
      };
      var originalReplaceState = history.replaceState;
      history.replaceState = function() {
        var result = originalReplaceState.apply(history, arguments);
        setTimeout(checkLocation, 0);
        return result;
      };
      window.addEventListener('popstate', function() { setTimeout(checkLocation, 0); }, false);
    })();
    """#

    private lazy var webView: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        // PiP kapalı: uygulamadan çıkıldığında video/ses yüzen pencerede veya
        // arka planda devam etmemeli.
        configuration.allowsPictureInPictureMediaPlayback = false
        // AirPlay v1'de kapalı; ses/görüntü yalnız bu cihazda oynar.
        configuration.allowsAirPlayForMediaPlayback = false
        // Oynatma yalnızca kullanıcı dokunuşuyla başlar; sayfa kendi kendine
        // sesli oynatma başlatamaz.
        if #available(iOS 10.0, *) {
            configuration.mediaTypesRequiringUserActionForPlayback = .all
        }
        configuration.preferences.javaScriptEnabled = true
        if #available(iOS 14.0, *) {
            configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        }
        configuration.websiteDataStore = .default()
        configuration.userContentController.add(self.messageProxy, name: self.nativeMessageName)
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.videoBridgeScript,
                         injectionTime: .atDocumentEnd,
                         forMainFrameOnly: true)
        )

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
        configureAudioSession(activate: true)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasLoaded else { return }
        hasLoaded = true
        loadInitialPage()
    }

    deinit {
        progressObservation?.invalidate()
        backObservation?.invalidate()
        forwardObservation?.invalidate()
        [interruptionObserver, routeChangeObserver,
         backgroundObserver, foregroundObserver].forEach {
            if let observer = $0 {
                NotificationCenter.default.removeObserver(observer)
            }
        }
        if isViewLoaded {
            webView.configuration.userContentController
                .removeScriptMessageHandler(forName: nativeMessageName)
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
        // Son YouTube sayfasını hatırla; yalnızca geçerli bir gezinme adresi
        // geri yüklenir, video izleme URL'leri ve geçersiz adresler hariç.
        if let saved = UserDefaults.standard.string(forKey: lastPageKey),
           let url = URL(string: saved),
           let host = url.host?.lowercased(),
           host == "youtube.com" || host.hasSuffix(".youtube.com"),
           Self.videoInfo(from: url) == nil {
            errorView.isHidden = true
            webView.load(URLRequest(url: url))
        } else {
            loadHome()
        }
    }

    // MARK: - Audio session

    /// WKWebView ve yerel oynatıcı medyası uygulamanın ses oturumunu kullanır.
    /// `.playback` kategorisi olmadan iPad'in sessiz anahtarı sesi tamamen
    /// susturur. Oturum yalnızca uygulama ön plandayken etkin tutulur.
    private func configureAudioSession(activate: Bool) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        if activate {
            try? session.setActive(true)
        } else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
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
                    // Telefon görüşmesi, FaceTime, Siri veya interkom medyayı
                    // hemen susturmalı.
                    self.pausePlayback()
                case .ended:
                    // Yalnızca ses oturumunu geri aç; oynatma kendiliğinden başlamaz.
                    self.configureAudioSession(activate: true)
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
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main) { [weak self] _ in
                guard let self = self else { return }
                // Arka planda ses çalma yok: medyayı duraklat ve ses
                // oturumunu kapat. Uygulama askıya alınırken ses kesilir.
                self.pausePlayback()
                self.configureAudioSession(activate: false)
            }
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main) { [weak self] _ in
                // Yalnızca ses oturumunu yeniden yapılandır; oynatmayı
                // kendiliğinden başlatma.
                self?.configureAudioSession(activate: true)
            }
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

    // MARK: - Native playback handoff

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == nativeMessageName else { return }
        guard let body = message.body as? [String: Any],
              let videoID = body["id"] as? String,
              YouTubeStreamService.isValidVideoID(videoID) else { return }
        let startTime = Self.parseStartTime(body["t"] as? String)
        presentNativePlayer(videoID: videoID, startTime: startTime)
    }

    private func presentNativePlayer(videoID: String, startTime: TimeInterval) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.presentNativePlayer(videoID: videoID, startTime: startTime)
            }
            return
        }
        guard YouTubeStreamService.isValidVideoID(videoID), activePlayer == nil else { return }
        pauseWebMedia()

        let player = YouTubeNativePlayerViewController(videoID: videoID, startTime: startTime)
        player.modalPresentationStyle = .fullScreen
        player.onClose = { [weak self] in
            self?.activePlayer = nil
        }
        activePlayer = player
        present(player, animated: true, completion: nil)
    }

    private static func videoInfo(from url: URL) -> (id: String, startTime: TimeInterval)? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              var host = components.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        if host.hasPrefix("m.") { host.removeFirst(2) }

        let query = components.queryItems ?? []
        let rawTime = query.first(where: { $0.name == "t" })?.value

        if host == "youtu.be" {
            let id = components.path.split(separator: "/").first.map(String.init) ?? ""
            guard YouTubeStreamService.isValidVideoID(id) else { return nil }
            return (id, parseStartTime(rawTime))
        }

        guard host == "youtube.com" else { return nil }

        if components.path == "/watch" {
            guard let id = query.first(where: { $0.name == "v" })?.value,
                  YouTubeStreamService.isValidVideoID(id) else { return nil }
            return (id, parseStartTime(rawTime))
        }

        if components.path.hasPrefix("/shorts/") {
            let rest = components.path.dropFirst("/shorts/".count)
            let id = rest.split(separator: "/").first.map(String.init) ?? ""
            guard YouTubeStreamService.isValidVideoID(id) else { return nil }
            return (id, parseStartTime(rawTime))
        }

        return nil
    }

    private static func parseStartTime(_ raw: String?) -> TimeInterval {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return 0 }
        if let seconds = Double(raw), seconds.isFinite {
            return max(0, seconds)
        }

        var total: Double = 0
        var number = ""
        let lowered = raw.lowercased()
        for character in lowered {
            if let digit = character.wholeNumberValue {
                number.append(String(digit))
            } else if character == "h" || character == "m" || character == "s" {
                guard let value = Double(number) else {
                    number = ""
                    continue
                }
                switch character {
                case "h": total += value * 3600
                case "m": total += value * 60
                case "s": total += value
                default: break
                }
                number = ""
            } else if character != " " {
                number = ""
            }
        }
        if let value = Double(number) {
            total += value
        }
        return max(0, total)
    }

    // MARK: - Playback helpers

    private func pauseWebMedia() {
        guard isViewLoaded, webView.url != nil else { return }
        let script = """
        document.querySelectorAll('video,audio').forEach(function(e){
          try { e.pause(); e.muted = true; } catch (_) {}
        });
        """
        webView.evaluateJavaScript(script, completionHandler: nil)
        if #available(iOS 15.0, *) {
            webView.pauseAllMediaPlayback(completionHandler: nil)
        }
    }

    /// Sayfadaki ve açık yerel oynatıcıdaki tüm medyayı duraklatır. Arka plana
    /// geçerken, ses kesintisinde veya kulaklık çıkarıldığında kullanılır;
    /// hiçbir zaman oynatmayı kendi kendine yeniden başlatmaz.
    private func pausePlayback() {
        guard isViewLoaded else { return }
        activePlayer?.pauseForExternalEvent()
        pauseWebMedia()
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
            let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
            if isMainFrame, let info = Self.videoInfo(from: url) {
                decisionHandler(.cancel)
                presentNativePlayer(videoID: info.id, startTime: info.startTime)
                return
            }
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
           host == "youtube.com" || host.hasSuffix(".youtube.com"),
           Self.videoInfo(from: url) == nil {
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
            if let info = Self.videoInfo(from: url) {
                presentNativePlayer(videoID: info.id, startTime: info.startTime)
                return nil
            }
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

// MARK: - Weak message proxy

/// `WKUserContentController` mesaj işleyicisini güçlü tutar; bu vekil döngüyü önler.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
        super.init()
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}
