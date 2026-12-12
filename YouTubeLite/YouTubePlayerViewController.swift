import UIKit
import WebKit
import AVFoundation

/// YouTube Lite'ın ana ekranı.
///
/// Gerçek mobil YouTube sitesini `WKWebView` içinde gösterir; böylece kullanıcı
/// arama yapabilir, ana sayfayı gezebilir ve Google hesabıyla oturum açabilir
/// (çerezler `WKWebsiteDataStore.default()` ile kalıcıdır).
///
/// Oynatma bilinçli olarak web oynatıcıya bırakılmaz: bir video sayfası
/// (`/watch`, `/shorts`, ...) açıldığı anda video kimliği yakalanır, akışlar
/// `YouTubeStreamService` ile çözülür ve video yerel `AVPlayer` oynatıcısında
/// açılır. Böylece iOS 12'de web oynatıcının siyah ekran sorunu yaşanmaz ve
/// dublajlı ses dilleri seçilebilir.
final class YouTubePlayerViewController: UIViewController,
                                         WKScriptMessageHandler,
                                         WKNavigationDelegate,
                                         WKUIDelegate {

    private let homeURL = URL(string: "https://m.youtube.com/")!
    private let lastPageKey = "YouTubeLite.lastPage"
    private let messageHandler = "ytLitePlayback"

    private let progressView = UIProgressView(progressViewStyle: .bar)
    private let toolbar = UIToolbar()
    private let errorView = UIView()
    private let errorLabel = makeLabel("YouTube sayfası yüklenemedi",
                                       size: 15, weight: .semibold)
    private let errorHint = makeLabel("Bağlantınızı kontrol edip yeniden deneyin.",
                                      size: 12, color: Theme.textSecondary)
    private let retryButton = UIButton(type: .system)
    private let loadingOverlay = UIView()
    private let loadingSpinner = UIActivityIndicatorView(style: .whiteLarge)
    private let loadingLabel = makeLabel("Video hazırlanıyor…",
                                         size: 13, color: Theme.textSecondary)

    private var backItem: UIBarButtonItem!
    private var forwardItem: UIBarButtonItem!
    private var reloadItem: UIBarButtonItem!

    private var progressObservation: NSKeyValueObservation?
    private var backObservation: NSKeyValueObservation?
    private var forwardObservation: NSKeyValueObservation?

    private var lastPresentedVideoID: String?
    private var isResolving = false
    private lazy var messageProxy = WeakScriptMessageHandler(self)

    /// Safari gibi görünen bir UA: YouTube'un H.264 akışları sunmasını ve
    /// Google oturum açma akışının mümkün olduğunca çalışmasını sağlar.
    private var safariUserAgent: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let major = max(12, version.majorVersion)
        return "Mozilla/5.0 (iPad; CPU OS \(version.majorVersion)_\(version.minorVersion) like Mac OS X) " +
            "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(major).0 Mobile/15E148 Safari/604.1"
    }

    private lazy var webView: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.allowsAirPlayForMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.javaScriptEnabled = true
        // Oturum çerezlerinin uygulama yeniden açıldığında korunması için.
        configuration.websiteDataStore = .default()
        configuration.userContentController.add(messageProxy, name: messageHandler)
        configuration.userContentController.addUserScript(
            WKUserScript(source: nativeBridgeScript,
                         injectionTime: .atDocumentEnd,
                         forMainFrameOnly: true))

        let web = WKWebView(frame: .zero, configuration: configuration)
        web.customUserAgent = safariUserAgent
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.translatesAutoresizingMaskIntoConstraints = false
        return web
    }()

    /// Web sayfasındaki video navigasyonunu yakalar. YouTube mobil site bir
    /// SPA olduğu için adres değişimi `WKNavigationDelegate`'e düşmez; bu
    /// yüzden `yt-navigate-finish` + URL kontrolü kullanılır.
    private let nativeBridgeScript = """
    (function(){
      if (window.__ytLiteNativeBridge) { return; }
      window.__ytLiteNativeBridge = true;
      window.__ytLiteNativeOpened = null;

      function videoID() {
        try {
          var u = location.href;
          var m = u.match(/[?&]v=([A-Za-z0-9_-]{11})/);
          if (!m) { m = u.match(/\\/(?:shorts|embed|live|v)\\/([A-Za-z0-9_-]{11})/); }
          if (!m) { m = u.match(/youtu\\.be\\/([A-Za-z0-9_-]{11})/); }
          return m ? m[1] : null;
        } catch (e) { return null; }
      }

      function pauseMedia() {
        try {
          var els = document.querySelectorAll('video,audio');
          for (var i = 0; i < els.length; i++) {
            try { els[i].pause(); els[i].muted = true; } catch (e) {}
          }
        } catch (e) {}
      }

      function notifyID(id) {
        if (!id) { return; }
        if (window.__ytLiteNativeOpened === id) { return; }
        window.__ytLiteNativeOpened = id;
        pauseMedia();
        try {
          window.webkit.messageHandlers.ytLitePlayback.postMessage('video:' + id);
        } catch (e) {}
      }

      function check() {
        var id = videoID();
        if (!id) { return; }
        if (window.__ytLiteNativeOpened === id) {
          // The web player must stay silent while the native player is open.
          pauseMedia();
          return;
        }
        notifyID(id);
      }

      window.__ytLiteResetGuard = function() {
        if (!videoID()) {
          window.__ytLiteNativeOpened = null;
          pauseMedia();
        }
      };

      document.addEventListener('click', function(e){
        try {
          var el = e.target;
          var a = el && el.closest ? el.closest('a[href]') : null;
          if (!a) { return; }
          var m = (a.href || '').match(/[?&]v=([A-Za-z0-9_-]{11})/);
          if (m) { notifyID(m[1]); }
        } catch (err) {}
      }, true);
      document.addEventListener('yt-navigate-finish', function(){ setTimeout(check, 350); }, true);
      window.addEventListener('popstate', function(){ setTimeout(check, 350); }, true);
      setInterval(check, 1200);
    })();
    """

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        title = "YouTube"
        navigationItem.largeTitleDisplayMode = .never

        setupToolbar()
        setupWebView()
        setupProgress()
        setupErrorView()
        setupLoadingOverlay()
        observeWebView()
        activateAudioSession()
        loadInitialPage()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    deinit {
        progressObservation?.invalidate()
        backObservation?.invalidate()
        forwardObservation?.invalidate()
    }

    // MARK: - Setup

    private func setupWebView() {
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: toolbar.topAnchor)
        ])
    }

    private func setupProgress() {
        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.progressTintColor = Theme.accent
        progressView.trackTintColor = .clear
        view.addSubview(progressView)
        NSLayoutConstraint.activate([
            progressView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            progressView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 2)
        ])
    }

    private func setupToolbar() {
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        toolbar.barStyle = .black
        toolbar.isTranslucent = false
        toolbar.tintColor = Theme.accent
        view.addSubview(toolbar)

        backItem = symbolItem("chevron.left", fallback: "Geri", action: #selector(goBackTapped))
        forwardItem = symbolItem("chevron.right", fallback: "İleri", action: #selector(goForwardTapped))
        reloadItem = symbolItem("arrow.clockwise", fallback: "Yenile", action: #selector(reloadTapped))
        let homeItem = symbolItem("house", fallback: "Ana", action: #selector(homeTapped))
        let pasteItem = symbolItem("doc.on.clipboard", fallback: "Yapıştır", action: #selector(pasteTapped))
        let shareItem = symbolItem("square.and.arrow.up", fallback: "Paylaş", action: #selector(shareTapped))

        let flexible = UIBarButtonItem(barButtonSystemItem: .flexibleSpace,
                                       target: nil, action: nil)
        toolbar.items = [backItem, forwardItem, homeItem, reloadItem, flexible,
                         pasteItem, shareItem]

        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            toolbar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
        updateNavigationButtons()
    }

    private func symbolItem(_ systemName: String,
                            fallback: String,
                            action: Selector) -> UIBarButtonItem {
        if #available(iOS 13.0, *), let image = UIImage(systemName: systemName) {
            return UIBarButtonItem(image: image, style: .plain, target: self, action: action)
        }
        return UIBarButtonItem(title: fallback, style: .plain, target: self, action: action)
    }

    private func setupErrorView() {
        errorView.translatesAutoresizingMaskIntoConstraints = false
        errorView.backgroundColor = Theme.background
        errorView.isHidden = true
        view.addSubview(errorView)
        NSLayoutConstraint.activate([
            errorView.topAnchor.constraint(equalTo: webView.topAnchor),
            errorView.leadingAnchor.constraint(equalTo: webView.leadingAnchor),
            errorView.trailingAnchor.constraint(equalTo: webView.trailingAnchor),
            errorView.bottomAnchor.constraint(equalTo: webView.bottomAnchor)
        ])

        [errorLabel, errorHint, retryButton].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            errorView.addSubview($0)
        }
        errorLabel.textColor = Theme.text
        errorLabel.textAlignment = .center

        errorHint.numberOfLines = 0
        errorHint.textAlignment = .center

        retryButton.setTitle("Yeniden dene", for: .normal)
        retryButton.setTitleColor(Theme.text, for: .normal)
        retryButton.titleLabel?.font = Theme.font(14, weight: .semibold)
        retryButton.backgroundColor = Theme.accentSoft
        retryButton.layer.cornerRadius = 9
        retryButton.contentEdgeInsets = UIEdgeInsets(top: 10, left: 22, bottom: 10, right: 22)
        retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)

        NSLayoutConstraint.activate([
            errorLabel.centerXAnchor.constraint(equalTo: errorView.centerXAnchor),
            errorLabel.centerYAnchor.constraint(equalTo: errorView.centerYAnchor, constant: -30),
            errorLabel.leadingAnchor.constraint(greaterThanOrEqualTo: errorView.leadingAnchor, constant: 24),
            errorLabel.trailingAnchor.constraint(lessThanOrEqualTo: errorView.trailingAnchor, constant: -24),

            errorHint.topAnchor.constraint(equalTo: errorLabel.bottomAnchor, constant: 8),
            errorHint.centerXAnchor.constraint(equalTo: errorView.centerXAnchor),
            errorHint.leadingAnchor.constraint(greaterThanOrEqualTo: errorView.leadingAnchor, constant: 24),
            errorHint.trailingAnchor.constraint(lessThanOrEqualTo: errorView.trailingAnchor, constant: -24),

            retryButton.topAnchor.constraint(equalTo: errorHint.bottomAnchor, constant: 18),
            retryButton.centerXAnchor.constraint(equalTo: errorView.centerXAnchor)
        ])
    }

    private func setupLoadingOverlay() {
        loadingOverlay.translatesAutoresizingMaskIntoConstraints = false
        loadingOverlay.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        loadingOverlay.isHidden = true
        view.addSubview(loadingOverlay)
        NSLayoutConstraint.activate([
            loadingOverlay.topAnchor.constraint(equalTo: webView.topAnchor),
            loadingOverlay.leadingAnchor.constraint(equalTo: webView.leadingAnchor),
            loadingOverlay.trailingAnchor.constraint(equalTo: webView.trailingAnchor),
            loadingOverlay.bottomAnchor.constraint(equalTo: webView.bottomAnchor)
        ])

        loadingSpinner.translatesAutoresizingMaskIntoConstraints = false
        loadingSpinner.color = .white
        loadingSpinner.hidesWhenStopped = true
        loadingOverlay.addSubview(loadingSpinner)

        loadingLabel.translatesAutoresizingMaskIntoConstraints = false
        loadingLabel.textAlignment = .center
        loadingOverlay.addSubview(loadingLabel)

        NSLayoutConstraint.activate([
            loadingSpinner.centerXAnchor.constraint(equalTo: loadingOverlay.centerXAnchor),
            loadingSpinner.centerYAnchor.constraint(equalTo: loadingOverlay.centerYAnchor, constant: -14),
            loadingLabel.topAnchor.constraint(equalTo: loadingSpinner.bottomAnchor, constant: 12),
            loadingLabel.centerXAnchor.constraint(equalTo: loadingOverlay.centerXAnchor)
        ])
    }

    private func observeWebView() {
        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) {
            [weak self] web, _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.progressView.progress = Float(web.estimatedProgress)
                self.progressView.isHidden = web.estimatedProgress >= 0.99
            }
        }
        backObservation = webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.updateNavigationButtons() }
        }
        forwardObservation = webView.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.updateNavigationButtons() }
        }
    }

    private func loadInitialPage() {
        let saved = UserDefaults.standard.string(forKey: lastPageKey)
        if let saved = saved, let url = URL(string: saved), !Self.isWatchURL(url) {
            webView.load(URLRequest(url: url))
        } else {
            webView.load(URLRequest(url: homeURL))
        }
    }

    // MARK: - Actions

    @objc private func goBackTapped() {
        webView.goBack()
    }

    @objc private func goForwardTapped() {
        webView.goForward()
    }

    @objc private func homeTapped() {
        webView.load(URLRequest(url: homeURL))
    }

    @objc private func reloadTapped() {
        if webView.url == nil {
            webView.load(URLRequest(url: homeURL))
        } else {
            webView.reload()
        }
    }

    @objc private func retryTapped() {
        errorView.isHidden = true
        webView.reload()
    }

    @objc private func pasteTapped() {
        guard let text = UIPasteboard.general.string,
              let id = extractVideoID(from: text) else {
            let alert = UIAlertController(
                title: "Panoda bağlantı yok",
                message: "Önce YouTube'dan bir video bağlantısı kopyalayın.",
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Tamam", style: .default))
            present(alert, animated: true)
            return
        }
        openNative(videoID: id)
    }

    @objc private func shareTapped() {
        let url = webView.url ?? homeURL
        let activity = UIActivityViewController(activityItems: [url],
                                                applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.barButtonItem = toolbar.items?.last
        }
        present(activity, animated: true)
    }

    // MARK: - Native playback

    private func openNative(videoID: String) {
        guard !isResolving else { return }
        guard videoID.range(of: "^[A-Za-z0-9_-]{11}$",
                            options: .regularExpression) != nil else { return }
        guard lastPresentedVideoID != videoID else { return }

        isResolving = true
        showLoading(true, message: "Video hazırlanıyor…")
        pauseWebMedia()

        YouTubeStreamService.shared.load(videoID: videoID) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isResolving = false
                self.showLoading(false)

                switch result {
                case .success(let info):
                    guard let track = info.audioTracks.first(where: { $0.isDefault })
                            ?? info.audioTracks.first else {
                        self.presentFailure("Bu videonun ses akışı bulunamadı.")
                        return
                    }
                    self.lastPresentedVideoID = videoID
                    let player = YouTubeNativePlayerViewController(info: info,
                                                                  track: track,
                                                                  startTime: 0)
                    player.onClose = { [weak self] in
                        self?.nativePlayerClosed()
                    }
                    self.present(player, animated: true)
                case .failure(let error):
                    let text = (error as? LocalizedError)?.errorDescription
                        ?? error.localizedDescription
                    self.presentFailure("Video açılamadı: \(text)")
                }
            }
        }
    }

    private func nativePlayerClosed() {
        lastPresentedVideoID = nil
        guard let url = webView.url else { return }
        if Self.isWatchURL(url) {
            // İzleme sayfasında kalmak yerine sonuçlara/ana sayfaya dön; aksi
            // halde web oynatıcı arkada kendiliğinden çalmaya çalışabilir.
            if webView.canGoBack {
                webView.goBack()
            } else {
                webView.load(URLRequest(url: homeURL))
            }
        } else {
            webView.evaluateJavaScript("window.__ytLiteResetGuard && window.__ytLiteResetGuard();")
        }
    }

    private func presentFailure(_ message: String) {
        let alert = UIAlertController(title: "Oynatılamadı",
                                      message: message,
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Tamam", style: .default))
        present(alert, animated: true)
    }

    private func showLoading(_ show: Bool, message: String? = nil) {
        loadingOverlay.isHidden = !show
        if let message = message { loadingLabel.text = message }
        if show {
            loadingSpinner.startAnimating()
        } else {
            loadingSpinner.stopAnimating()
        }
    }

    private func pauseWebMedia() {
        webView.evaluateJavaScript(
            "(function(){var e=document.querySelectorAll('video,audio');" +
            "for(var i=0;i<e.length;i++){try{e[i].pause();e[i].muted=true;}catch(x){}}})();")
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }

    // MARK: - Helpers

    private func updateNavigationButtons() {
        backItem?.isEnabled = webView.canGoBack
        forwardItem?.isEnabled = webView.canGoForward
    }

    private static func isWatchURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), host.contains("youtube.com") else {
            return false
        }
        let path = url.path.lowercased()
        return path.hasPrefix("/watch") || path.hasPrefix("/shorts") ||
            path.hasPrefix("/embed") || path.hasPrefix("/live")
    }

    private func extractVideoID(from raw: String?) -> String? {
        guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        if text.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil {
            return text
        }
        guard let url = URL(string: text) else { return nil }
        if let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "v" })?.value,
           value.count >= 6 {
            return value
        }
        let host = url.host?.lowercased() ?? ""
        let parts = url.pathComponents.filter { $0 != "/" }
        if host == "youtu.be" || host.hasSuffix(".youtu.be") {
            return parts.first
        }
        if let index = parts.firstIndex(where: {
            $0 == "shorts" || $0 == "embed" || $0 == "live" || $0 == "v"
        }), parts.indices.contains(index + 1) {
            return parts[index + 1]
        }
        return nil
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == messageHandler,
              let body = message.body as? String else { return }
        if body == "play" {
            activateAudioSession()
            return
        }
        if body.hasPrefix("video:") {
            openNative(videoID: String(body.dropFirst("video:".count)))
        }
    }
}

// MARK: - WKNavigationDelegate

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
            if !Self.isWatchURL(url) {
                UserDefaults.standard.set(url.absoluteString, forKey: lastPageKey)
            }
        }
        webView.evaluateJavaScript("window.__ytLiteResetGuard && window.__ytLiteResetGuard();")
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

    private func handleWebError(_ error: Error) {
        let code = (error as NSError).code
        if code == NSURLErrorCancelled { return }
        progressView.isHidden = true
        errorHint.text = error.localizedDescription
        errorView.isHidden = false
        updateNavigationButtons()
    }

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil,
           let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }
}

/// `WKUserContentController` message handler'ı güçlü tutar; bu sarmalayıcı
/// view controller'ın serbest kalmasını engellememek için zayıf referans tutar.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var delegate: WKScriptMessageHandler?

    init(_ delegate: WKScriptMessageHandler) {
        self.delegate = delegate
        super.init()
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}
