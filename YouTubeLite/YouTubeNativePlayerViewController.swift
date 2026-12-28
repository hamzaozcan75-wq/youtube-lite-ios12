import UIKit
import AVFoundation
import QuartzCore

/// YouTube videosunu seçilebilir ses parçasıyla oynatan yerel oynatıcı.
///
/// YouTube adaptif akışları video ve sesi ayrı parçalar olarak sunar. Bu ekran
/// sessiz bir video `AVPlayer`'ı ile seçili sesi çalan ikinci bir `AVPlayer`'ı
/// tek bir durum makinesi altında yönetir. PiP, arka plan sesi ve AirPlay gibi
/// karmaşık özellikler bilinçli olarak kapsam dışıdır.
final class YouTubeNativePlayerViewController: UIViewController {

    enum PlaybackState: Equatable {
        case loading
        case ready
        case playing
        case paused
        case ended
        case switchingAudio
        case failed(String)
    }

    // MARK: - Public callbacks

    /// Oynatıcı kapandığında çağrılır. Sunan ekran referansını temizler.
    var onClose: (() -> Void)?

    // MARK: - Inputs

    private let videoID: String
    private var startTime: TimeInterval

    // MARK: - Playback

    private let videoPlayer = AVPlayer()
    private let audioPlayer = AVPlayer()
    private let videoView = UIView()
    private var playerLayer: AVPlayerLayer!

    private var streamInfo: YouTubeStreamInfo?
    private var selectedTrack: YouTubeAudioTrack?
    private var state: PlaybackState = .loading
    private var duration: TimeInterval = 0
    private var lastKnownTime: TimeInterval = 0
    private var shouldAutoPlayWhenReady = true
    private var autoRecoveryAttempted = false
    private var recoveryGuardBaseline: TimeInterval?
    private var isRecovering = false
    private var isDismissing = false

    // MARK: - Operations / synchronization

    private var operationToken = 0
    private var loadGeneration = 0
    private var isSeeking = false
    private var isScrubbing = false
    private var isFinishingPreparation = false
    private var isCorrectingDrift = false
    private var lastDriftCorrectionTime: CFTimeInterval = 0
    private var videoReady = false
    private var audioReady = false

    private var videoItemObservation: NSKeyValueObservation?
    private var audioItemObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?
    private var timer: Timer?
    private var operationTimeoutWorkItem: DispatchWorkItem?

    private static let preferredLanguageKey = "YouTubeLite.preferredAudioLanguage"

    // MARK: - UI

    private let overlay = UIView()
    private let spinner = UIActivityIndicatorView(style: .whiteLarge)
    private let statusLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private let bufferingSpinner = UIActivityIndicatorView(style: .whiteLarge)

    private let topBar = UIView()
    private let bottomBar = UIView()
    private let closeButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let audioButton = UIButton(type: .system)
    private let playButton = UIButton(type: .system)
    private let slider = UISlider()
    private let timeLabel = UILabel()

    // MARK: - Init

    init(videoID: String, startTime: TimeInterval = 0) {
        self.videoID = videoID
        self.startTime = max(0, startTime)
        self.lastKnownTime = max(0, startTime)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        teardownPlayback()
    }

    // MARK: - Lifecycle

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return .lightContent
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        setupVideoLayer()
        setupOverlay()
        setupBufferingSpinner()
        setupTopBar()
        setupBottomBar()
        observePlaybackNotifications()
        startTimer()

        loadStreams(preservingTime: startTime, shouldPlay: true, isRecovery: false)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        activateAudioSession()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed || presentingViewController?.isBeingDismissed == true {
            loadGeneration += 1
            operationToken += 1
            timer?.invalidate()
            timer = nil
            operationTimeoutWorkItem?.cancel()
            operationTimeoutWorkItem = nil
            pausePlayers()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController?.isBeingDismissed == true {
            teardownPlayback()
            let callback = onClose
            onClose = nil
            callback?()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        playerLayer.frame = videoView.bounds
    }

    /// Uygulama arka plana geçtiğinde, ses kesintisinde veya kulaklık
    /// çıkarıldığında sunan ekran tarafından çağrılır.
    func pauseForExternalEvent() {
        guard isViewLoaded else { return }
        shouldAutoPlayWhenReady = false
        switch state {
        case .playing:
            pausePlayers()
            transition(to: .paused)
        case .paused, .ended, .ready:
            pausePlayers()
        default:
            // Yükleme/değiştirme sırasında hazır olunca otomatik başlamayı engelle.
            break
        }
    }

    // MARK: - Setup

    private func setupVideoLayer() {
        videoView.translatesAutoresizingMaskIntoConstraints = false
        videoView.backgroundColor = .black
        view.addSubview(videoView)
        videoView.pinEdges(to: view)

        let layer = AVPlayerLayer(player: videoPlayer)
        layer.videoGravity = .resizeAspect
        videoView.layer.addSublayer(layer)
        playerLayer = layer

        videoPlayer.isMuted = true
        videoPlayer.actionAtItemEnd = .pause
        videoPlayer.automaticallyWaitsToMinimizeStalling = true
        // AirPlay v1'de kapalı: video ve ses ayrı oynatıcılarda olduğu için
        // harici cihaza yalnız birinin gitmesi sessiz video veya sessiz ses üretir.
        videoPlayer.allowsExternalPlayback = false

        audioPlayer.volume = 1
        audioPlayer.actionAtItemEnd = .pause
        audioPlayer.automaticallyWaitsToMinimizeStalling = true
        audioPlayer.allowsExternalPlayback = false
    }

    private func setupOverlay() {
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        view.addSubview(overlay)
        overlay.pinEdges(to: view)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.color = .white
        spinner.hidesWhenStopped = true

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textColor = .white
        statusLabel.font = Theme.font(14, weight: .medium)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.text = "Video hazırlanıyor…"

        retryButton.translatesAutoresizingMaskIntoConstraints = false
        retryButton.setTitle("Yeniden dene", for: .normal)
        retryButton.setTitleColor(Theme.background, for: .normal)
        retryButton.titleLabel?.font = Theme.font(15, weight: .semibold)
        retryButton.backgroundColor = Theme.accent
        retryButton.layer.cornerRadius = 10
        retryButton.contentEdgeInsets = UIEdgeInsets(top: 10, left: 18, bottom: 10, right: 18)
        retryButton.isHidden = true
        retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [spinner, statusLabel, retryButton])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 14
        overlay.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: overlay.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: overlay.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: overlay.trailingAnchor, constant: -32),
            statusLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 420)
        ])
    }

    private func setupBufferingSpinner() {
        bufferingSpinner.translatesAutoresizingMaskIntoConstraints = false
        bufferingSpinner.color = .white
        bufferingSpinner.hidesWhenStopped = true
        view.addSubview(bufferingSpinner)
        NSLayoutConstraint.activate([
            bufferingSpinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            bufferingSpinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    private func setupTopBar() {
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        view.addSubview(topBar)

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setTitle("Kapat", for: .normal)
        closeButton.setTitleColor(.white, for: .normal)
        closeButton.titleLabel?.font = Theme.font(15, weight: .semibold)
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.textColor = .white
        titleLabel.font = Theme.font(14, weight: .semibold)
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        audioButton.translatesAutoresizingMaskIntoConstraints = false
        audioButton.setTitle("Ses parçası", for: .normal)
        audioButton.setTitleColor(.white, for: .normal)
        audioButton.titleLabel?.font = Theme.font(14, weight: .semibold)
        audioButton.contentHorizontalAlignment = .right
        audioButton.addTarget(self, action: #selector(audioTapped), for: .touchUpInside)

        [closeButton, titleLabel, audioButton].forEach { topBar.addSubview($0) }

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 48),

            closeButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 16),
            closeButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            audioButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -16),
            audioButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            audioButton.widthAnchor.constraint(lessThanOrEqualToConstant: 260),

            titleLabel.leadingAnchor.constraint(equalTo: closeButton.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: audioButton.leadingAnchor, constant: -12),
            titleLabel.centerYAnchor.constraint(equalTo: topBar.centerYAnchor)
        ])
    }

    private func setupBottomBar() {
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        view.addSubview(bottomBar)

        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.value = 0
        slider.minimumTrackTintColor = Theme.accent
        slider.maximumTrackTintColor = UIColor(white: 1.0, alpha: 0.28)
        slider.thumbTintColor = .white
        slider.addTarget(self, action: #selector(sliderTouchDown), for: .touchDown)
        slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)
        slider.addTarget(self, action: #selector(sliderTouchUp), for: .touchUpInside)
        slider.addTarget(self, action: #selector(sliderTouchUp), for: .touchUpOutside)
        slider.addTarget(self, action: #selector(sliderTouchCancelled), for: .touchCancel)

        playButton.translatesAutoresizingMaskIntoConstraints = false
        playButton.setTitle("▶︎", for: .normal)
        playButton.setTitleColor(.white, for: .normal)
        playButton.titleLabel?.font = Theme.font(22, weight: .semibold)
        playButton.addTarget(self, action: #selector(playTapped), for: .touchUpInside)

        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        timeLabel.text = "0:00 / 0:00"
        timeLabel.textColor = .white
        timeLabel.font = Theme.font(12, weight: .medium)
        timeLabel.textAlignment = .left

        [slider, playButton, timeLabel].forEach { bottomBar.addSubview($0) }

        NSLayoutConstraint.activate([
            bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            bottomBar.heightAnchor.constraint(equalToConstant: 88),

            slider.topAnchor.constraint(equalTo: bottomBar.topAnchor, constant: 10),
            slider.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor, constant: 16),
            slider.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -16),

            playButton.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor, constant: 12),
            playButton.topAnchor.constraint(equalTo: slider.bottomAnchor, constant: 4),
            playButton.widthAnchor.constraint(equalToConstant: 52),
            playButton.heightAnchor.constraint(equalToConstant: 40),

            timeLabel.leadingAnchor.constraint(equalTo: playButton.trailingAnchor, constant: 8),
            timeLabel.trailingAnchor.constraint(lessThanOrEqualTo: bottomBar.trailingAnchor, constant: -16),
            timeLabel.centerYAnchor.constraint(equalTo: playButton.centerYAnchor)
        ])
    }

    private func observePlaybackNotifications() {
        let center = NotificationCenter.default
        endObserver = center.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                         object: nil,
                                         queue: .main) { [weak self] note in
            guard let self = self, let item = note.object as? AVPlayerItem else { return }
            if item === self.videoPlayer.currentItem {
                self.handlePlaybackEnded()
            }
        }
        failureObserver = center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime,
                                             object: nil,
                                             queue: .main) { [weak self] note in
            guard let self = self, let item = note.object as? AVPlayerItem else { return }
            if case .switchingAudio = self.state { return }
            if case .loading = self.state { return }
            guard item === self.videoPlayer.currentItem || item === self.audioPlayer.currentItem else { return }
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            self.handlePlaybackFailure(message: "Oynatma kesildi. \(error?.localizedDescription ?? "")")
        }
    }

    // MARK: - State / UI

    private func transition(to newState: PlaybackState, message: String? = nil) {
        state = newState
        switch newState {
        case .loading:
            overlay.isHidden = false
            spinner.startAnimating()
            retryButton.isHidden = true
            statusLabel.text = message ?? "Video hazırlanıyor…"
            setControlsEnabled(false)
            audioButton.isEnabled = false
            bufferingSpinner.stopAnimating()

        case .switchingAudio:
            overlay.isHidden = false
            spinner.startAnimating()
            retryButton.isHidden = true
            statusLabel.text = message ?? "Ses parçası yükleniyor…"
            setControlsEnabled(false)
            audioButton.isEnabled = false
            bufferingSpinner.stopAnimating()

        case .ready, .playing, .paused, .ended:
            overlay.isHidden = true
            spinner.stopAnimating()
            retryButton.isHidden = true
            setControlsEnabled(true)
            audioButton.isEnabled = (streamInfo?.audioTracks.count ?? 0) > 1
            playButton.setTitle(newState == .playing ? "❚❚" : "▶︎", for: .normal)
            if newState != .playing {
                bufferingSpinner.stopAnimating()
            }

        case .failed(let errorMessage):
            overlay.isHidden = false
            spinner.stopAnimating()
            retryButton.isHidden = false
            statusLabel.text = message ?? errorMessage
            setControlsEnabled(false)
            audioButton.isEnabled = false
            bufferingSpinner.stopAnimating()
        }
    }

    private func setControlsEnabled(_ enabled: Bool) {
        playButton.isEnabled = enabled
        slider.isEnabled = enabled
    }

    private func updateBufferingIndicator() {
        guard state == .playing else {
            if bufferingSpinner.isAnimating { bufferingSpinner.stopAnimating() }
            return
        }
        let waiting = videoPlayer.timeControlStatus == .waitingToPlayAtSpecifiedRate ||
            audioPlayer.timeControlStatus == .waitingToPlayAtSpecifiedRate
        if waiting {
            if !bufferingSpinner.isAnimating { bufferingSpinner.startAnimating() }
        } else if bufferingSpinner.isAnimating {
            bufferingSpinner.stopAnimating()
        }
    }

    private func updateAudioButtonTitle() {
        if let track = selectedTrack {
            audioButton.setTitle("Ses parçası: \(track.name)", for: .normal)
        } else {
            audioButton.setTitle("Ses parçası", for: .normal)
        }
    }

    // MARK: - Loading streams

    private func loadStreams(preservingTime: TimeInterval, shouldPlay: Bool, isRecovery: Bool) {
        loadGeneration += 1
        let generation = loadGeneration
        operationToken += 1
        operationTimeoutWorkItem?.cancel()
        operationTimeoutWorkItem = nil
        isFinishingPreparation = false
        isSeeking = false
        shouldAutoPlayWhenReady = shouldPlay
        recoveryGuardBaseline = nil
        pausePlayers()
        clearItemObservers()
        transition(to: .loading, message: isRecovery ? "Video yeniden yükleniyor…" : "Video hazırlanıyor…")

        YouTubeStreamService.shared.load(videoID: videoID) { [weak self] result in
            guard let self = self, !self.isDismissing, self.loadGeneration == generation else { return }
            switch result {
            case .success(let info):
                self.isRecovering = false
                self.apply(streamInfo: info, resumeTime: preservingTime, shouldPlay: shouldPlay)
            case .failure(let error):
                self.isRecovering = false
                self.transition(to: .failed(error.localizedDescription))
            }
        }
    }

    private func apply(streamInfo info: YouTubeStreamInfo,
                       resumeTime: TimeInterval,
                       shouldPlay: Bool) {
        self.streamInfo = info
        self.duration = info.duration
        let clampedResume = max(0, min(resumeTime, info.duration > 0 ? info.duration : resumeTime))
        self.lastKnownTime = clampedResume
        titleLabel.text = info.title
        slider.minimumValue = 0
        slider.maximumValue = Float(max(1, info.duration))
        slider.value = Float(min(clampedResume, max(1, info.duration)))
        timeLabel.text = "\(formatTime(clampedResume)) / \(formatTime(info.duration))"

        guard let track = chooseTrack(from: info.audioTracks) else {
            transition(to: .failed("Bu video için oynatılabilir bir ses parçası bulunamadı."))
            return
        }
        selectedTrack = track
        updateAudioButtonTitle()
        preparePlayers(info: info, track: track, resumeTime: resumeTime, shouldPlay: shouldPlay)
    }

    private func chooseTrack(from tracks: [YouTubeAudioTrack]) -> YouTubeAudioTrack? {
        if let current = selectedTrack {
            if let same = tracks.first(where: { $0.id == current.id }) { return same }
        }
        if let savedLanguage = UserDefaults.standard.string(forKey: Self.preferredLanguageKey),
           !savedLanguage.isEmpty,
           let match = tracks.first(where: { languageCode(for: $0.id) == savedLanguage }) {
            return match
        }
        return tracks.first(where: { $0.isDefault }) ?? tracks.first
    }

    private func preparePlayers(info: YouTubeStreamInfo,
                                track: YouTubeAudioTrack,
                                resumeTime: TimeInterval,
                                shouldPlay: Bool) {
        operationToken += 1
        let token = operationToken
        operationTimeoutWorkItem?.cancel()
        operationTimeoutWorkItem = nil
        isFinishingPreparation = false
        pausePlayers()
        clearItemObservers()
        videoReady = false
        audioReady = false

        let videoItem = AVPlayerItem(url: info.videoURL)
        videoItem.preferredForwardBufferDuration = 10
        let audioItem = AVPlayerItem(url: track.url)
        audioItem.preferredForwardBufferDuration = 10

        videoPlayer.replaceCurrentItem(with: videoItem)
        audioPlayer.replaceCurrentItem(with: audioItem)

        videoItemObservation = videoItem.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self = self,
                      self.operationToken == token,
                      self.videoPlayer.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    self.videoReady = true
                    self.maybeFinishPreparing(token: token,
                                              resumeTime: resumeTime,
                                              shouldPlay: shouldPlay)
                case .failed:
                    self.handlePlaybackFailure(
                        message: "Video akışı yüklenemedi. \(item.error?.localizedDescription ?? "")"
                    )
                default:
                    break
                }
            }
        }

        audioItemObservation = audioItem.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self = self,
                      self.operationToken == token,
                      self.audioPlayer.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    self.audioReady = true
                    self.maybeFinishPreparing(token: token,
                                              resumeTime: resumeTime,
                                              shouldPlay: shouldPlay)
                case .failed:
                    self.handlePlaybackFailure(
                        message: "Ses akışı yüklenemedi. \(item.error?.localizedDescription ?? "")"
                    )
                default:
                    break
                }
            }
        }

        scheduleTimeout(seconds: 25) { [weak self] in
            guard let self = self, self.operationToken == token, self.state == .loading else { return }
            self.handlePlaybackFailure(message: "Video yüklenemedi. Bağlantınızı kontrol edip yeniden deneyin.")
        }
    }

    private func maybeFinishPreparing(token: Int, resumeTime: TimeInterval, shouldPlay: Bool) {
        guard videoReady, audioReady else { return }
        guard case .loading = state else { return }
        guard !isFinishingPreparation else { return }
        isFinishingPreparation = true
        operationTimeoutWorkItem?.cancel()
        operationTimeoutWorkItem = nil

        let clamped = max(0, min(resumeTime, duration > 0 ? duration : resumeTime))
        isSeeking = true
        seekBoth(to: clamped) { [weak self] in
            guard let self = self, self.operationToken == token, !self.isDismissing else { return }
            self.isSeeking = false
            self.lastKnownTime = clamped

            if self.duration <= 0, let item = self.videoPlayer.currentItem {
                let seconds = CMTimeGetSeconds(item.duration)
                if seconds.isFinite && seconds > 0 {
                    self.duration = seconds
                    self.slider.maximumValue = Float(seconds)
                }
            }

            let shouldResume = shouldPlay && self.shouldAutoPlayWhenReady
            if shouldResume {
                self.activateAudioSession()
                self.startBothPlayers()
                self.transition(to: .playing)
            } else {
                self.transition(to: .paused)
            }
        }
    }

    private func seekBoth(to seconds: TimeInterval, completion: @escaping () -> Void) {
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        let group = DispatchGroup()
        group.enter()
        videoPlayer.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            group.leave()
        }
        group.enter()
        audioPlayer.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            group.leave()
        }
        group.notify(queue: .main) {
            completion()
        }
    }

    private func startBothPlayers() {
        if autoRecoveryAttempted {
            // Otomatik kurtarmadan sonra en az 2 sn kesintisiz oynatma olmadan
            // yeni bir otomatik kurtarmayı tetikleme (sonsuz döngü koruması).
            recoveryGuardBaseline = lastKnownTime
        }
        videoPlayer.play()
        audioPlayer.play()
    }

    private func pausePlayers() {
        videoPlayer.pause()
        audioPlayer.pause()
    }

    // MARK: - Playback controls

    @objc private func playTapped() {
        guard !isDismissing else { return }
        switch state {
        case .playing:
            shouldAutoPlayWhenReady = false
            pausePlayers()
            transition(to: .paused)

        case .paused, .ready:
            shouldAutoPlayWhenReady = true
            activateAudioSession()
            startBothPlayers()
            transition(to: .playing)

        case .ended:
            operationToken += 1
            let token = operationToken
            isSeeking = true
            shouldAutoPlayWhenReady = true
            seekBoth(to: 0) { [weak self] in
                guard let self = self, self.operationToken == token, !self.isDismissing else { return }
                self.isSeeking = false
                self.lastKnownTime = 0
                if self.shouldAutoPlayWhenReady {
                    self.activateAudioSession()
                    self.startBothPlayers()
                    self.transition(to: .playing)
                } else {
                    self.transition(to: .paused)
                }
            }

        default:
            break
        }
    }

    @objc private func sliderTouchDown() {
        guard canScrub else { return }
        isScrubbing = true
    }

    @objc private func sliderChanged() {
        guard isScrubbing else { return }
        let value = Double(slider.value)
        timeLabel.text = "\(formatTime(value)) / \(formatTime(duration))"
    }

    @objc private func sliderTouchUp() {
        guard isScrubbing else { return }
        isScrubbing = false
        performSeek(to: Double(slider.value))
    }

    @objc private func sliderTouchCancelled() {
        guard isScrubbing else { return }
        isScrubbing = false
        updateProgress()
    }

    private var canScrub: Bool {
        switch state {
        case .playing, .paused, .ended, .ready:
            return true
        default:
            return false
        }
    }

    private func performSeek(to time: TimeInterval) {
        guard canScrub else { return }
        let wasPlaying = (state == .playing)
        let clamped = max(0, min(time, duration > 0 ? duration : time))
        operationToken += 1
        let token = operationToken
        operationTimeoutWorkItem?.cancel()
        operationTimeoutWorkItem = nil
        isSeeking = true
        seekBoth(to: clamped) { [weak self] in
            guard let self = self, self.operationToken == token, !self.isDismissing else { return }
            self.isSeeking = false
            self.lastKnownTime = clamped
            if wasPlaying && self.shouldAutoPlayWhenReady {
                self.startBothPlayers()
                self.transition(to: .playing)
            } else {
                self.transition(to: .paused)
            }
        }
    }

    @objc private func audioTapped() {
        guard let info = streamInfo, info.audioTracks.count > 1 else { return }
        switch state {
        case .playing, .paused, .ended, .ready:
            break
        default:
            return
        }

        let sheet = UIAlertController(title: "Ses parçası", message: nil, preferredStyle: .actionSheet)
        for track in info.audioTracks {
            let isSelected = track.id == selectedTrack?.id
            let suffix = track.isDefault ? " (Varsayılan)" : ""
            let title = (isSelected ? "✓ " : "") + track.name + suffix
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.selectTrack(track)
            })
        }
        sheet.addAction(UIAlertAction(title: "Vazgeç", style: .cancel, handler: nil))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = audioButton
            popover.sourceRect = audioButton.bounds
        }
        present(sheet, animated: true, completion: nil)
    }

    private func selectTrack(_ track: YouTubeAudioTrack) {
        guard let selected = selectedTrack, selected.id != track.id else { return }
        switch state {
        case .playing, .paused, .ended, .ready:
            break
        default:
            return
        }
        switchAudio(to: track)
    }

    private func switchAudio(to track: YouTubeAudioTrack) {
        guard let previousTrack = selectedTrack, previousTrack.id != track.id else { return }

        let shouldPlay: Bool
        let resumeTime: TimeInterval
        switch state {
        case .playing:
            shouldPlay = true
            resumeTime = currentPlaybackTime()
        case .paused, .ready:
            shouldPlay = false
            resumeTime = currentPlaybackTime()
        case .ended:
            shouldPlay = false
            resumeTime = 0
        default:
            return
        }

        operationToken += 1
        let token = operationToken
        operationTimeoutWorkItem?.cancel()
        operationTimeoutWorkItem = nil
        shouldAutoPlayWhenReady = shouldPlay
        pausePlayers()
        isSeeking = false
        transition(to: .switchingAudio)
        audioItemObservation?.invalidate()
        audioItemObservation = nil

        let item = AVPlayerItem(url: track.url)
        item.preferredForwardBufferDuration = 10
        audioPlayer.replaceCurrentItem(with: item)

        audioItemObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            DispatchQueue.main.async {
                guard let self = self,
                      self.operationToken == token,
                      self.audioPlayer.currentItem === observed,
                      self.state == .switchingAudio else { return }
                switch observed.status {
                case .readyToPlay:
                    self.operationTimeoutWorkItem?.cancel()
                    self.operationTimeoutWorkItem = nil
                    let clamped = max(0, min(resumeTime, self.duration > 0 ? self.duration : resumeTime))
                    self.isSeeking = true
                    self.seekBoth(to: clamped) { [weak self] in
                        guard let self = self, self.operationToken == token, !self.isDismissing else { return }
                        self.isSeeking = false
                        self.selectedTrack = track
                        UserDefaults.standard.set(self.languageCode(for: track.id),
                                                  forKey: Self.preferredLanguageKey)
                        self.updateAudioButtonTitle()
                        self.lastKnownTime = clamped
                        if shouldPlay && self.shouldAutoPlayWhenReady {
                            self.activateAudioSession()
                            self.startBothPlayers()
                            self.transition(to: .playing)
                        } else {
                            self.transition(to: .paused)
                        }
                    }
                case .failed:
                    self.revertAudioSwitch(previousTrack: previousTrack,
                                           resumeTime: resumeTime,
                                           shouldPlay: shouldPlay,
                                           message: "Ses parçası yüklenemedi. \(observed.error?.localizedDescription ?? "")")
                default:
                    break
                }
            }
        }

        scheduleTimeout(seconds: 20) { [weak self] in
            guard let self = self, self.operationToken == token, self.state == .switchingAudio else { return }
            self.revertAudioSwitch(previousTrack: previousTrack,
                                   resumeTime: resumeTime,
                                   shouldPlay: shouldPlay,
                                   message: "Ses parçası zamanında yüklenemedi.")
        }
    }

    private func revertAudioSwitch(previousTrack: YouTubeAudioTrack,
                                   resumeTime: TimeInterval,
                                   shouldPlay: Bool,
                                   message: String) {
        guard state == .switchingAudio, !isDismissing else { return }
        operationTimeoutWorkItem?.cancel()
        operationTimeoutWorkItem = nil
        audioItemObservation?.invalidate()
        audioItemObservation = nil

        let token = operationToken
        let item = AVPlayerItem(url: previousTrack.url)
        item.preferredForwardBufferDuration = 10
        audioPlayer.replaceCurrentItem(with: item)

        audioItemObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            DispatchQueue.main.async {
                guard let self = self,
                      self.operationToken == token,
                      self.audioPlayer.currentItem === observed,
                      self.state == .switchingAudio else { return }
                switch observed.status {
                case .readyToPlay:
                    self.operationTimeoutWorkItem?.cancel()
                    self.operationTimeoutWorkItem = nil
                    let clamped = max(0, min(resumeTime, self.duration > 0 ? self.duration : resumeTime))
                    self.isSeeking = true
                    self.seekBoth(to: clamped) { [weak self] in
                        guard let self = self, self.operationToken == token, !self.isDismissing else { return }
                        self.isSeeking = false
                        self.selectedTrack = previousTrack
                        self.updateAudioButtonTitle()
                        self.lastKnownTime = clamped
                        if shouldPlay && self.shouldAutoPlayWhenReady {
                            self.activateAudioSession()
                            self.startBothPlayers()
                            self.transition(to: .playing)
                        } else {
                            self.transition(to: .paused)
                        }
                        self.presentAlert(title: "Ses parçası değiştirilemedi", message: message)
                    }
                case .failed:
                    self.pausePlayers()
                    self.transition(to: .failed("Ses parçası oynatılamadı. \(observed.error?.localizedDescription ?? "")"))
                default:
                    break
                }
            }
        }

        scheduleTimeout(seconds: 20) { [weak self] in
            guard let self = self, self.operationToken == token, self.state == .switchingAudio else { return }
            self.pausePlayers()
            self.transition(to: .failed("Ses parçası oynatılamadı. Yeniden deneyin."))
        }
    }

    // MARK: - Timer / sync

    private func startTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        switch state {
        case .playing:
            updateBufferingIndicator()
            updateProgress()
            if autoRecoveryAttempted,
               let baseline = recoveryGuardBaseline,
               lastKnownTime - baseline >= 2.0 {
                // Oynatma kısa süre de olsa ilerledi: ileride URL süresi dolarsa
                // yeniden otomatik kurtarmaya izin ver.
                autoRecoveryAttempted = false
                recoveryGuardBaseline = nil
            }
            checkCurrentItemsForFailure()
            correctDriftIfNeeded()
        case .paused, .ready:
            updateBufferingIndicator()
            updateProgress()
            checkCurrentItemsForFailure()
        case .ended:
            updateBufferingIndicator()
        default:
            updateBufferingIndicator()
        }
    }

    private func updateProgress() {
        guard !isScrubbing, !isSeeking else { return }
        let current = currentPlaybackTime()
        guard current.isFinite, current >= 0 else { return }
        lastKnownTime = current
        if duration > 0 {
            slider.value = Float(min(current, duration))
        }
        timeLabel.text = "\(formatTime(current)) / \(formatTime(duration))"
    }

    private func currentPlaybackTime() -> TimeInterval {
        let seconds = CMTimeGetSeconds(videoPlayer.currentTime())
        if seconds.isFinite && seconds >= 0 {
            return seconds
        }
        return lastKnownTime
    }

    private func checkCurrentItemsForFailure() {
        if let item = videoPlayer.currentItem, item.status == .failed {
            handlePlaybackFailure(message: "Video oynatılamadı. \(item.error?.localizedDescription ?? "")")
        } else if let item = audioPlayer.currentItem, item.status == .failed {
            handlePlaybackFailure(message: "Ses oynatılamadı. \(item.error?.localizedDescription ?? "")")
        }
    }

    private func correctDriftIfNeeded() {
        guard state == .playing,
              !isSeeking,
              !isScrubbing,
              !isCorrectingDrift,
              videoPlayer.timeControlStatus == .playing,
              audioPlayer.timeControlStatus == .playing,
              videoPlayer.currentItem?.status == .readyToPlay,
              audioPlayer.currentItem?.status == .readyToPlay else { return }

        let now = CACurrentMediaTime()
        guard now - lastDriftCorrectionTime >= 1.5 else { return }

        let videoSeconds = CMTimeGetSeconds(videoPlayer.currentTime())
        let audioSeconds = CMTimeGetSeconds(audioPlayer.currentTime())
        guard videoSeconds.isFinite, audioSeconds.isFinite else { return }

        let drift = audioSeconds - videoSeconds
        guard abs(drift) > 0.45 else { return }

        lastDriftCorrectionTime = now
        isCorrectingDrift = true
        if drift > 0 {
            // Ses önde: videoyu ses saatine yakala.
            videoPlayer.seek(to: audioPlayer.currentTime(),
                             toleranceBefore: .zero,
                             toleranceAfter: .zero) { [weak self] _ in
                DispatchQueue.main.async { self?.isCorrectingDrift = false }
            }
        } else {
            // Video önde: sesi video saatine yakala.
            audioPlayer.seek(to: videoPlayer.currentTime(),
                             toleranceBefore: .zero,
                             toleranceAfter: .zero) { [weak self] _ in
                DispatchQueue.main.async { self?.isCorrectingDrift = false }
            }
        }
    }

    private func handlePlaybackEnded() {
        switch state {
        case .playing, .paused:
            break
        default:
            return
        }
        pausePlayers()
        let end = duration > 0 ? duration : currentPlaybackTime()
        lastKnownTime = end
        slider.value = Float(end)
        timeLabel.text = "\(formatTime(end)) / \(formatTime(end))"
        transition(to: .ended)
    }

    // MARK: - Failure / recovery

    private func handlePlaybackFailure(message: String) {
        guard !isDismissing, !isRecovering else { return }
        if case .switchingAudio = state { return }
        if case .failed = state { return }

        let current = currentPlaybackTime()
        let resumeTime = current > 0 ? current : lastKnownTime
        let wasActive: Bool
        switch state {
        case .playing, .loading:
            wasActive = true
        default:
            wasActive = false
        }
        let shouldResume = shouldAutoPlayWhenReady && wasActive
        pausePlayers()
        recoveryGuardBaseline = nil

        guard !autoRecoveryAttempted else {
            transition(to: .failed(message))
            return
        }

        autoRecoveryAttempted = true
        isRecovering = true
        YouTubeStreamService.shared.invalidate(videoID: videoID)
        loadStreams(preservingTime: resumeTime, shouldPlay: shouldResume, isRecovery: true)
    }

    @objc private func retryTapped() {
        guard !isDismissing else { return }
        autoRecoveryAttempted = false
        recoveryGuardBaseline = nil
        isRecovering = false
        YouTubeStreamService.shared.invalidate(videoID: videoID)
        loadStreams(preservingTime: lastKnownTime, shouldPlay: true, isRecovery: true)
    }

    @objc private func closeTapped() {
        guard !isDismissing else { return }
        isDismissing = true
        pausePlayers()
        dismiss(animated: true, completion: nil)
    }

    private func presentAlert(title: String, message: String) {
        guard presentedViewController == nil, !isDismissing else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Tamam", style: .default, handler: nil))
        present(alert, animated: true, completion: nil)
    }

    private func scheduleTimeout(seconds: TimeInterval, action: @escaping () -> Void) {
        operationTimeoutWorkItem?.cancel()
        let work = DispatchWorkItem { action() }
        operationTimeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func clearItemObservers() {
        videoItemObservation?.invalidate()
        videoItemObservation = nil
        audioItemObservation?.invalidate()
        audioItemObservation = nil
    }

    private func teardownPlayback() {
        loadGeneration += 1
        operationToken += 1
        timer?.invalidate()
        timer = nil
        operationTimeoutWorkItem?.cancel()
        operationTimeoutWorkItem = nil
        clearItemObservers()
        if let token = endObserver {
            NotificationCenter.default.removeObserver(token)
            endObserver = nil
        }
        if let token = failureObserver {
            NotificationCenter.default.removeObserver(token)
            failureObserver = nil
        }
        pausePlayers()
        videoPlayer.replaceCurrentItem(with: nil)
        audioPlayer.replaceCurrentItem(with: nil)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: - Audio session

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }

    // MARK: - Helpers

    private func languageCode(for trackID: String) -> String {
        return trackID.split(separator: ".").first.map(String.init) ?? trackID
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}
