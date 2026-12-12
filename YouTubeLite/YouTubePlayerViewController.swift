import UIKit

/// Native-only YouTube Lite launcher.
///
/// The old WKWebView ("other") player has been removed on purpose: on iOS 12
/// YouTube's browser player is unreliable. Playback now always goes through the
/// native AVPlayer pipeline (`YouTubeStreamService` + `YouTubeNativePlayerViewController`).
/// This screen only collects a YouTube link / video id and starts that path.
/// The audio language is selected inside the native player itself.
final class YouTubePlayerViewController: UIViewController, UITextFieldDelegate {

    private let lastKey = "YouTubeLite.lastVideoID"

    private let card = UIView()
    private let titleLabel = makeLabel("YouTube Lite", size: 22, weight: .bold)
    private let subtitleLabel = makeLabel("Bağlantıyı yapıştırın, yerel oynatıcıda açılsın. " +
                                          "Ses dili oynatıcı içindeki Ses menüsünden seçilir.",
                                          size: 13, color: Theme.textSecondary)
    private let fieldLabel = makeLabel("YouTube bağlantısı veya video kimliği",
                                       size: 12, weight: .medium, color: Theme.textSecondary)
    private let urlField = UITextField()
    private let playButton = UIButton(type: .system)
    private let pasteButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .whiteLarge)

    private var isLoading = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        title = "YouTube Lite"
        navigationItem.largeTitleDisplayMode = .never
        setupUI()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    // MARK: - UI

    private func setupUI() {
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = Theme.panel
        card.layer.cornerRadius = 16
        card.addBorder()
        view.addSubview(card)

        [titleLabel, subtitleLabel, fieldLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview($0)
        }
        titleLabel.textColor = Theme.text
        subtitleLabel.numberOfLines = 0

        urlField.translatesAutoresizingMaskIntoConstraints = false
        urlField.backgroundColor = Theme.field
        urlField.textColor = Theme.text
        urlField.tintColor = Theme.accent
        urlField.attributedPlaceholder = Theme.placeholder("https://youtu.be/VIDEOID  veya  VIDEOID")
        urlField.font = Theme.font(15)
        urlField.autocapitalizationType = .none
        urlField.autocorrectionType = .no
        urlField.keyboardType = .URL
        urlField.returnKeyType = .go
        urlField.clearButtonMode = .whileEditing
        urlField.delegate = self
        urlField.layer.cornerRadius = 10
        urlField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        urlField.leftViewMode = .always
        card.addSubview(urlField)

        playButton.translatesAutoresizingMaskIntoConstraints = false
        playButton.setTitle("Oynat", for: .normal)
        playButton.setTitleColor(.black, for: .normal)
        playButton.titleLabel?.font = Theme.font(15, weight: .semibold)
        playButton.backgroundColor = Theme.accent
        playButton.layer.cornerRadius = 10
        playButton.contentEdgeInsets = UIEdgeInsets(top: 12, left: 22, bottom: 12, right: 22)
        playButton.addTarget(self, action: #selector(playTapped), for: .touchUpInside)
        card.addSubview(playButton)

        pasteButton.translatesAutoresizingMaskIntoConstraints = false
        pasteButton.setTitle("Yapıştır", for: .normal)
        pasteButton.setTitleColor(Theme.accent, for: .normal)
        pasteButton.titleLabel?.font = Theme.font(15, weight: .medium)
        pasteButton.addTarget(self, action: #selector(pasteTapped), for: .touchUpInside)
        card.addSubview(pasteButton)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textColor = Theme.textSecondary
        statusLabel.font = Theme.font(12)
        statusLabel.numberOfLines = 0
        statusLabel.textAlignment = .center
        card.addSubview(statusLabel)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.color = Theme.accent
        spinner.hidesWhenStopped = true
        card.addSubview(spinner)

        NSLayoutConstraint.activate([
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -40),
            card.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            card.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),

            titleLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 22),
            titleLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            fieldLabel.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 22),
            fieldLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            fieldLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            urlField.topAnchor.constraint(equalTo: fieldLabel.bottomAnchor, constant: 8),
            urlField.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            urlField.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            urlField.heightAnchor.constraint(equalToConstant: 46),

            playButton.topAnchor.constraint(equalTo: urlField.bottomAnchor, constant: 18),
            playButton.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            playButton.heightAnchor.constraint(equalToConstant: 44),

            pasteButton.centerYAnchor.constraint(equalTo: playButton.centerYAnchor),
            pasteButton.leadingAnchor.constraint(equalTo: playButton.trailingAnchor, constant: 10),
            pasteButton.trailingAnchor.constraint(lessThanOrEqualTo: titleLabel.trailingAnchor),

            spinner.topAnchor.constraint(equalTo: playButton.bottomAnchor, constant: 16),
            spinner.centerXAnchor.constraint(equalTo: card.centerXAnchor),

            statusLabel.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 10),
            statusLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            statusLabel.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -22)
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)

        if let saved = UserDefaults.standard.string(forKey: lastKey), !saved.isEmpty {
            urlField.text = saved
        }
    }

    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }

    // MARK: - Actions

    @objc private func pasteTapped() {
        if let value = UIPasteboard.general.string, let id = extractVideoID(from: value) {
            urlField.text = id
            statusLabel.text = "Panodan alındı."
        } else if let value = UIPasteboard.general.string, !value.isEmpty {
            urlField.text = value
            statusLabel.text = "Yapıştırıldı."
        } else {
            statusLabel.text = "Panoda bir bağlantı bulunamadı."
        }
    }

    @objc private func playTapped() {
        resolveAndPlay()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        resolveAndPlay()
        return true
    }

    // MARK: - Playback flow

    private func resolveAndPlay() {
        view.endEditing(true)
        guard let id = extractVideoID(from: urlField.text) else {
            statusLabel.text = "Geçerli bir YouTube bağlantısı veya 11 karakterlik video kimliği girin."
            return
        }
        guard !isLoading else { return }

        setLoading(true, message: "Video akışları alınıyor…")
        YouTubeStreamService.shared.load(videoID: id) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.setLoading(false, message: nil)
                switch result {
                case .success(let info):
                    UserDefaults.standard.set(id, forKey: self.lastKey)
                    self.presentPlayer(info)
                case .failure(let error):
                    let text = (error as? LocalizedError)?.errorDescription
                        ?? error.localizedDescription
                    self.statusLabel.text = "Oynatılamadı: \(text)"
                }
            }
        }
    }

    private func presentPlayer(_ info: YouTubeStreamInfo) {
        guard let track = info.audioTracks.first(where: { $0.isDefault })
                ?? info.audioTracks.first else {
            statusLabel.text = "Bu videonun ses akışı bulunamadı."
            return
        }
        // The native player keeps the full audio track list, so the user can
        // switch the language from its "Ses" menu after playback starts.
        let player = YouTubeNativePlayerViewController(info: info, track: track, startTime: 0)
        present(player, animated: true)
    }

    private func setLoading(_ loading: Bool, message: String?) {
        isLoading = loading
        playButton.isEnabled = !loading
        playButton.alpha = loading ? 0.6 : 1.0
        if loading { spinner.startAnimating() } else { spinner.stopAnimating() }
        if let message = message {
            statusLabel.text = message
        } else if !loading {
            statusLabel.text = ""
        }
    }

    // MARK: - Video id parsing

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
}
