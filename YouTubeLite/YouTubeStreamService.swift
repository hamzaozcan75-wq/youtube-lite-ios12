import Foundation

/// Bir videonun seçilebilir ses parçası.
struct YouTubeAudioTrack: Equatable {
    let id: String
    let name: String
    let url: URL
    let isDefault: Bool
    let bitrate: Int
}

/// Yerel oynatıcının ihtiyaç duyduğu ayrı video ve ses akışları.
struct YouTubeStreamInfo {
    let videoID: String
    let title: String
    let duration: TimeInterval
    let videoURL: URL
    let videoHeight: Int
    let audioTracks: [YouTubeAudioTrack]
}

enum YouTubeStreamError: LocalizedError {
    case invalidVideoID
    case invalidResponse
    case unavailable(String)
    case noVideo
    case noAudio
    case http(Int)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidVideoID:
            return "Geçersiz video bağlantısı."
        case .invalidResponse:
            return "YouTube yanıtı okunamadı."
        case .unavailable(let reason):
            return reason
        case .noVideo:
            return "Bu video için uygun video akışı bulunamadı."
        case .noAudio:
            return "Bu video için uygun ses akışı bulunamadı."
        case .http(let code):
            return "YouTube sunucusu \(code) yanıtı verdi."
        case .network(let message):
            return "Bağlantı hatası: \(message)"
        }
    }
}

/// YouTube InnerTube `player` uç noktasından iOS 12 `AVPlayer`'ın oynatabileceği
/// ayrı video (H.264/MP4) ve çoklu ses (AAC/MP4) akışlarını çözer.
///
/// Tüm `load`/`invalidate` çağrıları ve tamamlama blokları ana iş parçacığında
/// çalışır. İstek yalnızca kullanıcı bir video açtığında yapılır; yanıtlar kısa
/// süreli bellekte tutulur.
final class YouTubeStreamService {
    static let shared = YouTubeStreamService()

    private struct InnerTubeClient {
        let name: String
        let version: String
        let clientNumber: String
        let userAgent: String
        let extraContext: [String: Any]
    }

    private struct AudioCandidate {
        let url: URL
        let bitrate: Int
        let score: Int
        let name: String
        let isDefault: Bool
    }

    private struct VideoCandidate {
        let itag: Int
        let url: URL
        let height: Int
    }

    private struct CachedStream {
        let info: YouTubeStreamInfo
        let timestamp: Date
    }

    private static let clients: [InnerTubeClient] = [
        InnerTubeClient(
            name: "IOS",
            version: "20.10.4",
            clientNumber: "5",
            userAgent: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_1_0 like Mac OS X;)",
            extraContext: [
                "deviceMake": "Apple",
                "deviceModel": "iPhone16,2",
                "osName": "iPhone",
                "osVersion": "18.1.0.22B83"
            ]
        ),
        InnerTubeClient(
            name: "ANDROID",
            version: "20.10.38",
            clientNumber: "3",
            userAgent: "com.google.android.youtube/20.10.38 (Linux; U; Android 14) gzip",
            extraContext: [
                "androidSdkVersion": 34,
                "osName": "Android",
                "osVersion": "14"
            ]
        )
    ]

    private let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")!
    private let cacheLifetime: TimeInterval = 300
    private var cache: [String: CachedStream] = [:]

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    private init() {}

    // MARK: - Public API

    func load(videoID: String,
              completion: @escaping (Result<YouTubeStreamInfo, YouTubeStreamError>) -> Void) {
        let work = { [weak self] in
            guard let self = self else { return }
            guard Self.isValidVideoID(videoID) else {
                completion(.failure(.invalidVideoID))
                return
            }

            if let cached = self.cache[videoID],
               Date().timeIntervalSince(cached.timestamp) < self.cacheLifetime {
                completion(.success(cached.info))
                return
            }

            self.cache.removeValue(forKey: videoID)
            self.attempt(clientIndex: 0,
                         videoID: videoID,
                         lastError: nil,
                         completion: completion)
        }

        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    func invalidate(videoID: String) {
        let remove: () -> Void = { [weak self] in
            guard let self = self else { return }
            self.cache.removeValue(forKey: videoID)
        }
        if Thread.isMainThread {
            remove()
        } else {
            DispatchQueue.main.async { remove() }
        }
    }

    static func isValidVideoID(_ videoID: String) -> Bool {
        return videoID.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil
    }

    // MARK: - InnerTube requests

    private func attempt(clientIndex: Int,
                         videoID: String,
                         lastError: YouTubeStreamError?,
                         completion: @escaping (Result<YouTubeStreamInfo, YouTubeStreamError>) -> Void) {
        guard clientIndex < Self.clients.count else {
            completion(.failure(lastError ?? .invalidResponse))
            return
        }

        let client = Self.clients[clientIndex]
        performRequest(client: client, videoID: videoID) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let data):
                do {
                    let info = try self.parse(videoID: videoID, data: data)
                    self.cache[videoID] = CachedStream(info: info, timestamp: Date())
                    completion(.success(info))
                } catch let error as YouTubeStreamError {
                    self.attempt(clientIndex: clientIndex + 1,
                                 videoID: videoID,
                                 lastError: error,
                                 completion: completion)
                } catch {
                    self.attempt(clientIndex: clientIndex + 1,
                                 videoID: videoID,
                                 lastError: .invalidResponse,
                                 completion: completion)
                }
            case .failure(let error):
                self.attempt(clientIndex: clientIndex + 1,
                             videoID: videoID,
                             lastError: error,
                             completion: completion)
            }
        }
    }

    private func performRequest(client: InnerTubeClient,
                                videoID: String,
                                completion: @escaping (Result<Data, YouTubeStreamError>) -> Void) {
        var clientContext: [String: Any] = [
            "clientName": client.name,
            "clientVersion": client.version,
            "hl": "tr",
            "gl": "TR"
        ]
        client.extraContext.forEach { clientContext[$0.key] = $0.value }

        let body: [String: Any] = [
            "context": ["client": clientContext],
            "videoId": videoID,
            "contentCheckOk": true,
            "racyCheckOk": true
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: body, options: []) else {
            DispatchQueue.main.async { completion(.failure(.invalidResponse)) }
            return
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = bodyData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(client.clientNumber, forHTTPHeaderField: "X-Youtube-Client-Name")
        request.setValue(client.version, forHTTPHeaderField: "X-Youtube-Client-Version")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("tr-TR,tr;q=0.9", forHTTPHeaderField: "Accept-Language")

        session.dataTask(with: request) { data, response, error in
            if let error = error {
                DispatchQueue.main.async {
                    completion(.failure(.network(error.localizedDescription)))
                }
                return
            }
            if let http = response as? HTTPURLResponse,
               !(200...299).contains(http.statusCode) {
                DispatchQueue.main.async { completion(.failure(.http(http.statusCode))) }
                return
            }
            guard let data = data, !data.isEmpty else {
                DispatchQueue.main.async { completion(.failure(.invalidResponse)) }
                return
            }
            DispatchQueue.main.async { completion(.success(data)) }
        }.resume()
    }

    // MARK: - Parsing

    private func parse(videoID: String, data: Data) throws -> YouTubeStreamInfo {
        guard let root = (try? JSONSerialization.jsonObject(with: data, options: [])) as? [String: Any] else {
            throw YouTubeStreamError.invalidResponse
        }

        if let playability = root["playabilityStatus"] as? [String: Any] {
            let status = playability["status"] as? String ?? ""
            if status != "OK" {
                let reason = playability["reason"] as? String
                throw YouTubeStreamError.unavailable(
                    (reason?.isEmpty == false ? reason! : "Video şu anda oynatılamıyor.")
                )
            }
        }

        let details = root["videoDetails"] as? [String: Any] ?? [:]
        let title = (details["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "YouTube"

        guard let streaming = root["streamingData"] as? [String: Any],
              let formats = streaming["adaptiveFormats"] as? [[String: Any]],
              !formats.isEmpty else {
            throw YouTubeStreamError.noVideo
        }

        var duration = Self.doubleValue(details["lengthSeconds"]) ?? 0
        if duration <= 0 {
            for format in formats {
                if let milliseconds = Self.doubleValue(format["approxDurationMs"]) {
                    duration = milliseconds / 1000.0
                    break
                }
            }
        }

        let video = try parseVideo(from: formats)
        let audioTracks = try parseAudioTracks(from: formats)

        return YouTubeStreamInfo(videoID: videoID,
                                 title: title,
                                 duration: max(0, duration),
                                 videoURL: video.url,
                                 videoHeight: video.height,
                                 audioTracks: audioTracks)
    }

    private func parseVideo(from formats: [[String: Any]]) throws -> VideoCandidate {
        var candidates: [VideoCandidate] = []
        for format in formats {
            guard let mime = (format["mimeType"] as? String)?.lowercased(),
                  mime.hasPrefix("video/mp4"),
                  mime.contains("avc1"),
                  let urlString = format["url"] as? String,
                  let url = URL(string: urlString) else { continue }
            let itag = Self.intValue(format["itag"]) ?? 0
            let height = Self.intValue(format["height"]) ?? 0
            candidates.append(VideoCandidate(itag: itag, url: url, height: height))
        }

        guard !candidates.isEmpty else { throw YouTubeStreamError.noVideo }

        // iOS 12'de güvenilir H.264/30fps itag'leri; 720p öncelikli, 1080p yedek.
        let preferredItags = [136, 135, 134, 133, 160, 137]
        for itag in preferredItags {
            if let match = candidates.first(where: { $0.itag == itag }) {
                return match
            }
        }

        let atMost720 = candidates
            .filter { $0.height > 0 && $0.height <= 720 }
            .sorted { $0.height > $1.height }
        if let match = atMost720.first { return match }

        let sortedByHeight = candidates.sorted { first, second in
            let h1 = first.height > 0 ? first.height : Int.max
            let h2 = second.height > 0 ? second.height : Int.max
            return h1 < h2
        }
        return sortedByHeight[0]
    }

    private func parseAudioTracks(from formats: [[String: Any]]) throws -> [YouTubeAudioTrack] {
        var order: [String] = []
        var tagged: [String: AudioCandidate] = [:]
        var untagged: AudioCandidate?

        for format in formats {
            guard let mime = (format["mimeType"] as? String)?.lowercased(),
                  mime.hasPrefix("audio/mp4"),
                  mime.contains("mp4a"),
                  let urlString = format["url"] as? String,
                  let url = URL(string: urlString) else { continue }

            let itag = Self.intValue(format["itag"]) ?? 0
            let bitrate = Self.intValue(format["bitrate"]) ?? 0
            let score: Int
            if itag == 140 {
                score = 2_000_000 + bitrate
            } else if itag == 139 {
                score = 1_000_000 + bitrate
            } else {
                score = bitrate
            }

            if let track = format["audioTrack"] as? [String: Any],
               let id = track["id"] as? String, !id.isEmpty {
                let displayName = track["displayName"] as? String
                let name = (displayName?.isEmpty == false ? displayName! : Self.languageName(for: id))
                let isDefault = (track["audioIsDefault"] as? Bool) ?? false
                let candidate = AudioCandidate(url: url,
                                               bitrate: bitrate,
                                               score: score,
                                               name: name,
                                               isDefault: isDefault)
                if !order.contains(id) { order.append(id) }
                if let current = tagged[id], current.score >= score { continue }
                tagged[id] = candidate
            } else {
                let candidate = AudioCandidate(url: url,
                                               bitrate: bitrate,
                                               score: score,
                                               name: "Orijinal",
                                               isDefault: true)
                if untagged == nil || (untagged?.score ?? 0) < score {
                    untagged = candidate
                }
            }
        }

        var tracks: [YouTubeAudioTrack] = order.compactMap { id in
            guard let candidate = tagged[id] else { return nil }
            return YouTubeAudioTrack(id: id,
                                     name: candidate.name,
                                     url: candidate.url,
                                     isDefault: candidate.isDefault,
                                     bitrate: candidate.bitrate)
        }

        if tracks.isEmpty, let candidate = untagged {
            tracks = [YouTubeAudioTrack(id: "default",
                                        name: "Orijinal",
                                        url: candidate.url,
                                        isDefault: true,
                                        bitrate: candidate.bitrate)]
        }

        guard !tracks.isEmpty else { throw YouTubeStreamError.noAudio }

        if let defaultIndex = tracks.firstIndex(where: { $0.isDefault }), defaultIndex > 0 {
            let defaultTrack = tracks.remove(at: defaultIndex)
            tracks.insert(defaultTrack, at: 0)
        }

        return tracks
    }

    // MARK: - Helpers

    private static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let value = value as? Int { return value }
        if let value = value as? String { return Int(value) }
        return nil
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let value = value as? Double { return value }
        if let value = value as? String { return Double(value) }
        return nil
    }

    private static func languageName(for trackID: String) -> String {
        let code = trackID.split(separator: ".").first.map(String.init) ?? trackID
        switch code {
        case "ar": return "Arapça"
        case "de": return "Almanca"
        case "en": return "İngilizce"
        case "es": return "İspanyolca"
        case "fr": return "Fransızca"
        case "hi": return "Hintçe"
        case "id": return "Endonezce"
        case "it": return "İtalyanca"
        case "ja": return "Japonca"
        case "ko": return "Korece"
        case "pt": return "Portekizce"
        case "ru": return "Rusça"
        case "tr": return "Türkçe"
        case "uk": return "Ukraynaca"
        case "vi": return "Vietnamca"
        case "zh": return "Çince"
        default: return code.uppercased()
        }
    }
}
