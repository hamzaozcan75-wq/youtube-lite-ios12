# YouTube Lite — Ses Parçası Seçimi ve Çok Dilli Oynatma Önerisi

*Tarih: 28 Aralık 2026 · İncelenen video: `DRGrTyG-gRY` (2:15:57) · Kapsam: iOS 12 / iPad hedefli YouTubeLite uygulamasına, ekran görüntüsündeki gibi "Ses parçası" seçimi eklenmesi*

> **Uygulama durumu (28 Aralık 2026):** Bu rapordaki hibrit mimari uygulandı.
> Eklenecek dosyalar `YouTubeLite/` altında oluşturuldu:
> `YouTubeStreamService.swift` (InnerTube `player`, `IOS` → `ANDROID` yedeği,
> yalnız H.264 `video/mp4` + AAC `audio/mp4`, `audioTrack` gruplama, 5 dk
> bellek içi önbellek) ve `YouTubeNativePlayerViewController.swift` (çift
> `AVPlayer`, tek durum makinesi, ses parçası değiştirme, drift düzeltme,
> otomatik akış yenileme, hata ekranı). `YouTubePlayerViewController.swift`
> video yakalama, minimal tıklama köprüsü, yerel oynatıcıya devir ve ortak
> duraklatma/arka plan davranışıyla güncellendi. PiP, AirPlay ve arka plan sesi
> kapalıdır. Cihaz derlemesi ve testleri macOS/Xcode gerektirir; bu oturumda
> Windows üzerinden yalnız kod ve belgeler hazırlanabildi. Aşağıdaki bölümler
> tasarım gerekçesi olarak korunmuştur; uygulama ayrıntıları için `README.md`
> ve kaynak dosyalara bakın.

---

## 1. Yönetici Özeti

**İstenen özellik:** Ekran görüntüsündeki YouTube Premium oynatıcısında olduğu gibi, videonun farklı dublaj/dil ses parçalarını (Türkçe, İngilizce, Japonca orijinal, vb.) listeleyip seçebilmek ve seçilen parçayı video ile senkron oynatabilmek.

**Mevcut durum:** Uygulama yalnızca `WKWebView` içinde `m.youtube.com` sayfasını gösterir; oynatma tamamen YouTube'un web oynatıcısındadır. Uygulamada yerel oynatıcı, akış çözümleyici veya ses parçası arayüzü yoktur. iOS 12 WebKit'te MSE bulunmadığı ve güncel YouTube web oynatıcısı modern JS/SABR gerektirdiği için ses parçası menüsü bu ortamda güvenilir şekilde çalışmaz; web sayfasına JS enjekte ederek de YouTube'un kendi oynatıcı menüsüne güvenilir biçimde müdahale edilemez.

**Canlı doğrulama (28 Aralık 2026):** Videoyu InnerTube `/youtubei/v1/player` üzerinden `IOS` istemcisiyle sorguladığımızda:

- `playabilityStatus.status = OK`
- **9 ayrı ses parçası** döndü: Türkçe (varsayılan), Japonca (orijinal), Arapça, İngilizce, İspanyolca, Fransızca, Korece, Portekizce, Çince.
- Ses parçaları `audio/mp4` (AAC) olarak `audioTrack` alanıyla geldi: itag **140** (128 kbps) ve **139** (48 kbps), doğrudan `url` ile.
- Video ayrı H.264 `video/mp4` akışları olarak geldi (itag 137/136/135/134/133/160 vb.); **muxed progressive `formats` yok** (0 adet).
- Bu yanıtta `hlsManifestUrl` **yok**; yalnızca `adaptiveFormats` ve `serverAbrStreamingUrl` (SABR) var.
- Seçilen ses (Türkçe) ve video URL'lerine yapılan `Range: bytes=0-1023` istekleri **HTTP 206** ile doğrudan oynatılabilir yanıt verdi.

**Öneri:** **Hibrit mimari** — Gezinme, arama, abonelik ve Google oturumu `WKWebView`'de kalır. Bir videoya tıklandığında uygulama `videoId`'yi yakalar, InnerTube'dan video + ses parçası listesini alır ve **yerel bir oynatıcıda** (sessiz video `AVPlayer` + seçili ses `AVPlayer`, senkronize) oynatır. "Ses parçası" menüsü bu listeden beslenir. Üçüncü taraf bağımlılık gerekmez; iOS 12'de yerleşik H.264/AAC çözücülerle çalışır. Depo geçmişindeki `79ac669` commit'inde bu mimarinin çalışan bir iskeleti (`YouTubeStreamService` + `YouTubeNativePlayerViewController`) mevcuttur; geri getirilip güncellenebilir.

**Tahmini efor:** 2,5–4 iş günü (Faz 0 spike + Faz 1 oynatma + Faz 2 ses menüsü + Faz 3 sağlamlaştırma).

---

## 2. Mevcut Uygulamanın Analizi

| Dosya / Bileşen | Bugünkü rolü | Ses parçası seçimi açısından değerlendirme |
|---|---|---|
| `YouTubeLite/YouTubePlayerViewController.swift` | `m.youtube.com`'u `WKWebView` içinde açar; Safari UA spoof'u (satır 50-51); MSE'ye müdahale yok; `decidePolicyFor` tüm http/https gezinmelerine izin verir | Oynatma Google'ın web sayfasının kontrolünde. Uygulamanın ses parçası listesine veya seçimine erişimi yok. `decidePolicyFor` (satır 396-418) video bağlantılarını yakalamak için hazır kanca noktası; ancak YouTube mobil sitesi SPA (`history.pushState`) kullandığı için tek başına yeterli olmayabilir |
| `pausePlayback` (satır 378-389) | Sayfadaki `video,audio` elemanlarını duraklatır | Yerel oynatıcıya geçince hem video hem ses `AVPlayer`'ını duraklatacak şekilde genişletilmeli |
| Ses oturumu yönetimi (satır 261-322) | `.playback` / `.moviePlayback`, kesinti, kulaklık çıkarma ve arka planda duraklatma | İyi durumda; yerel oynatıcıda aynı politika korunmalı (arka planda ses çalma yok) |
| `Info.plist` | ATS `NSAllowsArbitraryLoadsInWebContent = true`; arka plan ses modu yok; PiP kapalı | `googlevideo.com` HTTPS olduğundan yerel `URLSession`/`AVPlayer` için yeni ATS istisnası gerekmez. Değişiklik gerekmez |
| `project.yml` | Tek hedef, iOS 12.0, bağımlılık yok, kaynaklar `YouTubeLite/` altından otomatik | Yeni Swift dosyaları aynı klasöre eklenince otomatik dahil olur; bağımlılık eklenmez |
| `archive/docs/YouTubeLite-oynatma-analizi-2026.md` | Web oynatıcının kırık olduğu, InnerTube **HLS** + AVPlayer önerisi | **Güncellenmeli:** Canlı testte HLS manifestosu dönmedi; buna karşılık doğrudan `adaptiveFormats` (ayrı video + çoklu AAC ses) URL'leri çalıştı |
| `README.md` / `project.yml` yorumları | iOS 12'de MSE kapalı, progressive `itag 18` ile oynatma iddiası | **Güncellenmeli:** Test edilen yanıtta progressive `formats` boş; yalnız adaptif ayrı video/ses akışları var |

### 2.1. Depo geçmişindeki önemli fırsat

`git show 79ac669:IPTVLite/YouTubeStreamService.swift` ve `git show 79ac669:IPTVLite/YouTubeNativePlayerViewController.swift` dosyalarında bu ihtiyacın çalışan bir ön uygulaması bulunuyor:

- `adaptiveFormats` içinden `audioTrack` alanına göre ses parçalarını gruplama ve en iyi AAC akışını seçme (itag 140/139).
- Video için H.264 `video/mp4` itag 136/137 vb. seçimi.
- Sessiz video `AVPlayer` + seçili ses `AVPlayer` ikilisi, drift düzeltme, arama, parça değiştirme ve ses oturumu yönetimi.
- "Ses" butonu ile parça değiştirme (`UIAlertController` action sheet).

Bu kod sonraki commit'lerde (`27929f1`, `6edd1ef`) web oynatıcıya geri dönülürken kaldırılmış. Yeni geliştirme sıfırdan başlamak yerine bu iki dosyayı referans alıp mevcut mimariye taşımalı; ancak eski oynatıcıdaki "arka planda sesi devam ettirme" davranışı mevcut ürün kararına aykırı olduğu için kaldırılmalıdır.

### 2.2. Mevcut yaklaşımla neden olmuyor?

1. **iOS 12 WebKit'te MSE yoktur.** YouTube'un çağdaş web oynatıcısı MSE/DASH/SABR üzerine kuruludur; ekran görüntüsündeki "Ses parçası" menüsü de bu çağdaş oynatıcının arayüzüdür. iOS 12'de oynatıcı eski/uyumluluk yoluna düşer ya da hiç çalışmaz; çoklu ses parçası sunmaz.
2. **Sayfa JS'ine müdahale kırılgandır.** Güncel YouTube JS paketleri iOS 12 Safari 12 motorunun ayrıştıramadığı sözdizimi içerir. Enjekte edilecek bir betik YouTube'un kendi oynatıcı nesnesine ulaşsa bile, oynatıcı önce kendisi çalışmadığı için ses parçası listesi oluşmaz. Ayrıca Google sayfa yapısını değiştirdikçe kırılır.
3. **Uygulamanın akış çözümleme katmanı yok.** Ses parçası seçimi için önce videonun dil bazlı ses akışı URL'lerini ve dil adlarını bilmek gerekir; bugünkü uygulama yalnızca web sayfasının kendi oynatıcısını gösterdiğinden bu veriye sahip değildir.
4. **Progressive akışta çoklu ses yoktur.** Tek bir muxed `itag 18` akışı tek dil içerir; dublaj seçimi yalnızca ayrı ses akışları (`audioTrack`) ile mümkündür.

---

## 3. YouTube Çok Dilli Ses (MLA) Altyapısı — Doğrulama

Ekran görüntüsündeki videonun kimliği `DRGrTyG-gRY`'dir; süre 2:15:57 olup ekran görüntüsündeki `1:03:13 / 2:15:57` ile eşleşir. InnerTube `player` uç noktasına `IOS` istemcisiyle (`clientVersion 20.10.4`, `hl=tr`, `gl=TR`, videoId `DRGrTyG-gRY`) yapılan isteğin özeti:

| Alan | Sonuç |
|---|---|
| `playabilityStatus.status` | `OK` |
| `streamingData.formats` (muxed) | Boş (0) |
| `streamingData.hlsManifestUrl` | Yok |
| `streamingData.adaptiveFormats` | Video (H.264 `video/mp4`) + çok sayıda ses akışı |
| Varsayılan ses | `tr.3` — **Türkçe**, `audioIsDefault = true` |
| Diğer ses parçaları | `ja.4` **Japonca orijinal**, `ar.3` Arapça, `en.3` İngilizce, `es.3` İspanyolca, `fr.3` Fransızca, `ko.3` Korece, `pt.3` Portekizce, `zh.3` Çince |
| Ses formatları | `audio/mp4` itag 140 (~128 kbps) ve 139 (~48 kbps); ayrıca `audio/webm` (Opus) — **iOS 12 AVPlayer için uygun değil, filtrelenmeli** |
| Video formatları | `video/mp4` H.264 itag 137 (1080p), 136 (720p), 135 (480p), 134 (360p), 133 (240p), 160 (144p); ayrıca `video/webm` — filtrelenmeli |
| URL testi | Ses (`tr.3`, `ja.4`) ve video (137) URL'lerine Range isteği → **HTTP 206**, doğrudan oynatılabilir |
| Kimlik doğrulama | Bu istek çerezsiz/oturumsuz yapıldı; bu video için Premium/oturum gerekmedi |

### 3.1. İstemci tablosu gözlemi (aynı gün, aynı IP)

- `IOS` ve `ANDROID` istemcileri: `OK`, doğrudan `adaptiveFormats` URL'leri, çoklu ses parçaları.
- `TVHTML5`, `WEB`, `ANDROID_VR`: Bu istekte `LOGIN_REQUIRED` döndü.
- `WEB_EMBEDDED_PLAYER`: Hata/boş `streamingData`.

Sonuç: **v1 için birincil istemci `IOS`, yedek istemci `ANDROID`** olmalı; diğer istemciler oturum/PO Token gerektirebilir. İstemci adları/sürümleri zamanla değiştiği için tek bir sabitte tutulmalı ve kırıldığında güncellenmelidir.

### 3.2. Veri modeli (öneri)

```swift
struct YouTubeAudioTrack {
    let id: String            // "tr.3", "ja.4"
    let name: String          // "Türkçe", "Japonca orijinal" (displayName, hl=tr)
    let url: URL
    let bitrate: Int
    let isDefault: Bool
}

struct YouTubeStreamInfo {
    let videoID: String
    let title: String
    let duration: TimeInterval
    let videoURL: URL
    let videoHeight: Int
    let audioTracks: [YouTubeAudioTrack]   // en az 1 tane
}
```

### 3.3. Akış seçim kuralları

1. `audio/mp4` dışındaki sesleri (WebM/Opus) ele; yalnız `url` alanı olanları al.
2. `audioTrack.id` ile grupla; aynı id için en iyi akışı seç (itag 140 öncelikli, yoksa en yüksek bitrate; 139 yedek).
3. `audioTrack.displayName`'i başlık olarak kullan (`hl=tr` sayesinde Türkçe gelir); boşsa dil koduna göre yerel ada çevir (eski koddaki `languageName` haritası kullanılabilir).
4. `audioIsDefault == true` olan parçayı varsayılan seç. Hiç `audioTrack` meta verisi yoksa en iyi `audio/mp4` sesi "Orijinal" adıyla tek parça olarak sun.
5. Video için yalnız `video/mp4` (H.264) ve `url` alanı olanları al; varsayılan 720p (itag 136), istenirse 1080p (137) seçilebilir. Çok eski iPad'lerde 1080p yerine 720p daha güvenli başlangıçtır.
6. `signatureCipher`/`url` yoksa o formatı atla; v1'de şifre çözme (decipher/n-transform) yazma, yedek istemciye geç. Canlı testte doğrudan `url` çalıştı.
7. Yanıtı bellekte kısa süre önbellekle (videoId → StreamInfo, ~5 dk). URL'ler imzalı ve süreli (`expire` parametresi) olduğundan kalıcı önbelleğe yazma. Oynatma sırasında 403 alınırsa akışı yeniden çöz ve kaldığı saniyeden devam et.

---

## 4. Seçeneklerin Karşılaştırması

| # | Seçenek | Efor | iOS 12 uyumu | Ses parçası seçimi | Değerlendirme |
|---|---|---|---|---|---|
| 1 | Mevcut web oynatıcıda kalmak | 0 | Mevcut haliyle sınırlı | **Hayır** | Ekran görüntüsündeki menü elde edilemez; enjeksiyon kırılgan ve sayfa zaten yeni oynatıcı bekliyor |
| 2 | **Hibrit: WKWebView arayüz + InnerTube `adaptiveFormats` + çift AVPlayer** | Orta (2,5–4 gün) | **Yüksek** (yerel H.264/AAC) | **Evet** | **Önerilen.** Canlı testte akışlar doğrulandı; bağımlılık yok; geçmişte çalışan iskelet var |
| 3 | Hibrit + HLS tek AVPlayer + `AVMediaSelectionGroup` | Orta | Yüksek | Evet (manifest varsa) | Daha temiz senkron sağlar; ancak test edilen yanıtta `hlsManifestUrl` **yok**. Gelecekte HLS dönerse `StreamProvider` içinde opsiyonel ikinci yol olarak desteklenebilir |
| 4 | YouTube embed iframe / web oynatıcıya JS enjeksiyonu | Düşük | **Düşük** | Hayır | Aynı MSE/modern JS engeline takılır; menüye erişim garanti değil; sayfa değişince kırılır |
| 5 | VLC/FFmpeg gibi üçüncü taraf motor | Yüksek | Orta | Akış çözümlemesini yine uygulama yapmalı | Gereksiz ağır bağımlılık; AVPlayer AAC/H.264'ü zaten yerleşik çözer |
| 6 | Invidious/Piped gibi vekil sunucu | Düşük | Değişken | Sunucuya bağlı | Dış hizmet bağımlılığı, güvenilirlik ve gizlilik riski; yalnız uzun vadeli yedek olarak düşünülebilir |

### Neden HLS'e bağlanmamalı?

Önceki analiz raporu (`archive/docs/YouTubeLite-oynatma-analizi-2026.md`) HLS manifestosunu ana yol olarak önermişti. Bugünkü canlı yanıtta `IOS`/`ANDROID` istemcilerinden `hlsManifestUrl` gelmiyor; buna karşılık doğrudan `adaptiveFormats` URL'leri sorunsuz çalışıyor. Bu nedenle v1 **`adaptiveFormats` + çift AVPlayer** üzerine kurulmalı; HLS yolu ileride manifest dönerse eklenebilecek opsiyonel bir arka uç olarak soyutlanmalıdır. Böylece tek bir varsayıma kilitlenilmez.

---

## 5. Önerilen Mimari

```text
┌─────────────────────────────────────────────────────────────┐
│ WKWebView (m.youtube.com)                                   │
│ Arama, ana sayfa, abonelikler, Google oturumu — bugünkü gibi│
└───────────────────────┬─────────────────────────────────────┘
                        │  video linki: /watch?v=…, /shorts/…, youtu.be/…
                        │  (minimal JS köprüsü + decidePolicyFor)
                        ▼
              videoId (+ varsa t, liste bağlamı)
                        │
                        ▼
        ┌───────────────────────────────────┐
        │ YouTubeStreamService              │
        │  POST /youtubei/v1/player         │
        │  IOS → (hata/LOGIN_REQUIRED) →    │
        │  ANDROID                          │
        │  adaptiveFormats ayrıştırma       │
        │  kısa bellek içi önbellek          │
        └──────────────┬────────────────────┘
                       ▼
             YouTubeStreamInfo
             ├─ videoURL (H.264 mp4)
             └─ audioTracks[] (AAC mp4, displayName, default)
                       │
                       ▼
        ┌───────────────────────────────────┐
        │ YouTubeNativePlayerViewController │
        │  videoPlayer (sessiz, AVPlayerLayer)│
        │  audioPlayer (seçili parça, sesli) │
        │  "Ses parçası: Türkçe" menüsü      │
        │  drift düzeltme / arama / değiştirme│
        └───────────────────────────────────┘
                       │
                       ▼
        AVAudioSession .playback/.moviePlayback
        (mevcut kesinti/arka plan/kulaklık kuralları)
```

### 5.1. Dokunulacak / eklenecek dosyalar

**Yeni dosyalar (`YouTubeLite/` altına):**

1. `YouTubeStreamService.swift`
   - InnerTube isteği, istemci zinciri (`IOS` → `ANDROID`), `playabilityStatus` kontrolü, `adaptiveFormats` ayrıştırma, ses parçası gruplama, video seçimi, kısa önbellek.
   - Sabitler tek yerde: API anahtarı (opsiyonel), istemci adı/sürümü, UA, `hl=tr`, `gl=TR`, zaman aşımı (~20-25 sn).
   - Hata türleri: geçersiz yanıt, oynatılamıyor (neden), video akışı yok, ses akışı yok, ağ hatası.
2. `YouTubeNativePlayerViewController.swift`
   - Çift `AVPlayer` (sessiz video + sesli seçili parça), özel kontroller (kapat, başlık, "Ses parçası", oynat/duraklat, zaman çizelgesi, süre, yükleniyor/hata).
   - Parça değiştirme, drift düzeltme, arama, kesinti/arka plan/kulaklık davranışları.
   - Opsiyonel: son seçilen dili `UserDefaults`'ta hatırla; yeni videoda aynı `audioTrack.id` (veya dil kodu) varsa seç, yoksa videonun varsayılanına dön.
3. İsteğe bağlı `AudioTrackPickerViewController.swift` (veya başlangıçta `UIAlertController` action sheet)
   - Başlık: "Ses parçası"; her satırda dil adı, seçili olanda ✓, varsayılanda "Varsayılan" etiketi.
   - Tek parça varsa satırı gizle veya devre dışı "Orijinal" göster.

**Değiştirilecek dosya:** `YouTubeLite/YouTubePlayerViewController.swift`

- **Video yakalama:** `decidePolicyFor` içinde `http/https` URL'sini ayrıştır:
  - `youtube.com/watch` / `m.youtube.com/watch` → `v` parametresi
  - `youtube.com/shorts/<id>` → path
  - `youtu.be/<id>` → path
  - `youtube.com/live/<id>` ve diğer sayfalar: v1'de web'de bırakılabilir veya açık hata gösterilebilir.
  - Yakalanan URL'de `.cancel` dönüp yerel oynatıcıyı modal olarak sun; `t` parametresi varsa başlangıç süresi olarak aktar.
- **SPA yakalama:** `m.youtube.com` videoya tıklamada tam sayfa yüklemesi yapmadan `history.pushState` kullanabilir; bu nedenle `WKUserScript` + `WKScriptMessageHandler` ile yalnızca `a[href*="/watch"]`, `a[href*="/shorts/"]`, `youtu.be` tıklamalarını yakala, `preventDefault()` et ve Swift'e `videoId` gönder. Bu, "sayfaya hiç script enjekte etme" ilkesinin bilinçli ve sınırlı bir istisnasıdır; yalnız gezinme yakalama içindir, oynatıcıya/oynatmaya müdahale etmez. `decidePolicyFor` yine yedek katman olarak kalır.
- **Son sayfa hafızası:** `lastPageKey`'e yalnızca gezinme sayfalarını kaydet; watch URL'lerini kaydetmek açılışta tekrar yakalama döngüsü yaratabilir.
- **Oynatıcı açıkken arka plan:** Mevcut `backgroundObserver` / `interruptionObserver` / `routeChangeObserver` mantığına yerel oynatıcıyı da ekle (bildirim veya protokol/callback ile `pause()`); arka planda ses çalma yasağı korunur.
- **Mevcut hata ekranı ve araç çubuğu:** Korunur. WebView'a geri dönüldüğünde kullanıcı aynı sayfada kalır.

**Değişmeyenler:** `Info.plist` (HTTPS yeterli, yeni ATS istisnası gerekmez), `project.yml` (yeni dosyalar otomatik kaynak olur), `AppDelegate.swift`, `YouTubeLite/Theme.swift`.

### 5.2. Oynatma ve senkronizasyon ayrıntıları

- **Kurulum:** `videoPlayer` sessiz (`isMuted = true`), `audioPlayer` sesli (`volume = 1`). İkisi ayrı `AVPlayerItem` kullanır; `actionAtItemEnd = .pause`.
- **Başlatma:** Video hazır olunca isteğe bağlı kısa bir ses bekleme penceresi (ör. 2 sn) tanı; ses hazırsa aynı anda başlat, gecikirse videoyu sessiz başlatıp ses hazır olunca video zamanına hizala (eski koddaki `beginPlayback` / `alignAudioToVideo` yaklaşımı).
- **Parça değiştirme:** Video oynamaya devam ederken yalnız `audioPlayer` duraklatılır, yeni `AVPlayerItem` oluşturulur; `.readyToPlay` olunca `audioPlayer` video `currentTime`'ına sıfır toleransla aranır ve oynatılır. Başarısızlıkta kullanıcıya mesaj göster, mümkünse önceki parçaya dön. Konum kaybolmamalı (kabul: ±0,2 sn).
- **Drift düzeltme:** 0,5 sn'de bir zaman gözlemcisi; `|ses - video| > 0,4–0,5 sn` olduğunda geride kalan oynatıcıyı hedefe ara (eski koddaki gibi: ses öndeyse videoyu, video öndeyse sesi yakala). Sürekli mikro aramalardan kaçın.
- **Arama (seek):** Kaydırıcı bırakıldığında iki oynatıcı da hedefe sıfır toleransla aranır; oynatma durumu korunur.
- **Duraklatma/oynatma:** Kullanıcı kontrolü, kulaklık çıkarma, telefon araması/Siri kesintisi ve arka plana geçişte iki oynatıcı birlikte duraklatılır; kesinti bittiğinde ses oturumu yeniden etkinleştirilir ancak oynatma kendiliğinden başlatılmaz. Arka planda ses devam ettirilmez (mevcut ürün kararı).
- **PiP / AirPlay:** v1'de PiP kapalı kalmalı (mevcut uygulamada da bilinçli olarak kapalı; ayrı ses oynatıcısıyla PiP senkronu ek karmaşıklık getirir). AirPlay davranışı test edilip belgelenmeli.
- **Bellek/temizlik:** Ekran kapanırken `removeTimeObserver`, KVO ve bildirim gözlemcileri kaldırılır; iki oynatıcı da `pause()` + `replaceCurrentItem(with: nil)` yapılır.

### 5.3. Arayüz önerisi (ekran görüntüsüne paralel)

- Üst çubuk: **Kapat**, video başlığı, sağda **"Ses parçası: Türkçe ›"** butonu (ekran görüntüsündeki "Ses parçası — Türkçe" satırının yerel karşılığı).
- Butona basınca açılan seçim sayfası/action sheet:
  ```
  Ses parçası
  ✓ Türkçe              (Varsayılan)
    Japonca orijinal
    İngilizce
    Arapça
    İspanyolca
    Fransızca
    Korece
    Portekizce
    Çince
  ```
- Alt çubuk: oynat/duraklat, ilerleme çubuğu, `geçen / toplam` süre.
- Yükleniyor göstergesi ve açık hata metni ("Video akışı alınamadı. Yeniden dene"). Tek ses parçalı videolarda menüde tek satır ("Orijinal") görünür veya satır gizlenir.
- Son seçilen dil tercih olarak hatırlanabilir; ancak ilk açılışta videonun `audioIsDefault` parçası seçili gelmelidir.

---

## 6. Riskler ve Azaltma

| Risk | Etki | Azaltma |
|---|---|---|
| InnerTube istemci sürümlerinin bayatlaması veya yanıt şemasının değişmesi | Akış listesi alınamaz | İstemci sabitleri tek yerde; `IOS` → `ANDROID` yedek zinciri; net hata ekranı + yeniden dene; yt-dlp referansından güncelleme |
| Bazı videolarda `LOGIN_REQUIRED` / yaş kısıtı / özel video | Oynatılamaz | v1'de açık mesaj; ileride WKWebView çerezlerinden `SAPISID` alınıp `SAPISIDHASH` başlığıyla istek imzalama (Faz 3). Public videolar için gerekmez |
| Doğrudan URL'lerin süresinin dolması / 403 | Uzun oturumda oynatma kesilir | Bellekte kısa önbellek; 403'te akışları yenile ve mevcut saniyeden devam et; URL'leri diske yazma |
| `signatureCipher` / `n` dönüşümü gerekmesi | O akış oynatılamaz | v1'de yalnız doğrudan `url` olanları kullan, yedek istemciye geç; gerekirse ileride decipher modülü ekle |
| Çift AVPlayer senkron kayması / çift tamponlama | Dudak senkronu bozulur, takılma | Drift eşikli düzeltme, hazır olma durumlarını izleme, arama/parça değişiminde iki saati eşitleme; cihazda yoğun test |
| iOS 12 codec sınırı | Siyah ekran / sessizlik | Yalnız `video/mp4` H.264 ve `audio/mp4` AAC (itag 140/139) seç; WebM/VP9/AV1/Opus'u filtrele |
| YouTube mobil sitenin SPA yapısı | Video tıklaması yakalanmaz | Minimal `WKUserScript` tıklama köprüsü + `decidePolicyFor` yedeği; yakalama başarısızsa sayfa eskisi gibi web'de açılmaya devam eder |
| HLS'in ileride geri dönmesi / SABR zorunluluğu | Mimari tek varsayıma bağlanır | `StreamProvider` soyutlaması; HLS dönerse tek AVPlayer + `AVMediaSelectionGroup` ikinci uygulama olarak eklenebilir. SABR yalnız kalırsa uzun vadeli risk; izlenmeli |
| Google Hizmet Şartları / resmî olmayan API | Hukuki risk | Kişisel/sideload kullanım, içerik indirme yok, reklam engelleme yok; README'deki yasal not güncellenir |
| Arka planda ses sızıntısı | Ürün kararına aykırı | Yerel oynatıcıda da arka plana geçişte iki oynatıcı duraklatılır ve ses oturumu kapatılır |

---

## 7. Yol Haritası ve Efor

| Faz | İçerik | Efor | Çıktı |
|---|---|---|---|
| **0 — Cihaz doğrulaması (spike)** | iPad (iOS 12) üzerinde InnerTube `IOS`/`ANDROID` isteğini ve doğrudan `adaptiveFormats` URL'lerini dene; `DRGrTyG-gRY` için 9 ses + H.264 videoyu çift AVPlayer ile oynat; `m.youtube.com` tıklama yakalama davranışını gözle | 0,5 gün | Mimarinin cihazda çalıştığının kanıtı; varsa sürprizlerin erken görülmesi |
| **1 — Yerel oynatma** | `YouTubeStreamService` + `YouTubeModels`; eski `79ac669` oynatıcısını mevcut yapıya uyarlama; WKWebView'dan video yakalama; temel kontroller, yükleme/hata, ses oturumu ve duraklatma | 1–1,5 gün | Videolar yerel oynatıcıda açılır (tek ses parçalı videolar dahil) |
| **2 — Ses parçası seçimi** | "Ses parçası" menüsü/action sheet; gruplama, varsayılan seçim, oynatma sırasında parça değiştirme, konum koruma, son dil tercihi | 0,5–1 gün | `DRGrTyG-gRY` üzerinde 9 dil arasında geçiş; ekran görüntüsündeki deneyimin karşılığı |
| **3 — Sağlamlaştırma** | `IOS`→`ANDROID` yedek zinciri, 403 yenileme, bellek/temizlik, tek parça/erişilemez video durumları, README ve analiz raporunun güncellenmesi, test listesi | 0,5–1 gün | Yayına/sideload'a hazır, belgelenmiş sürüm |

Toplam: **~2,5–4 iş günü**. Üçüncü taraf bağımlılık ve proje yapısı değişikliği gerekmez.

---

## 8. Test ve Kabul Kriterleri

- [ ] `DRGrTyG-gRY` açıldığında başlık ve süre **2:15:57** doğru görünür.
- [ ] "Ses parçası" menüsünde **9 parça** listelenir; varsayılan olarak **Türkçe** seçilidir.
- [ ] Oynatma sırasında **Japonca orijinal** ve diğer dillere geçişte konum korunur (±0,2 sn), video baştan başlamaz, aynı anda iki ses duyulmaz.
- [ ] Geçişten sonra 30 sn boyunca dudak senkronu kabul edilebilir seviyede kalır (drift düzeltme çalışır).
- [ ] İleri/geri sarma, duraklatma, devam etme parça değişimi sonrasında da iki akışta tutarlı çalışır.
- [ ] Tek ses parçalı sıradan bir video sessizlik/siyah ekran olmadan açılır; menüde tek "Orijinal" görünür veya menü gizlenir.
- [ ] `t=...` parametreli bağlantı doğru saniyeden başlar.
- [ ] Uygulama arka plana alınınca ses kesilir; ön plana dönünce kendiliğinden çalmaz.
- [ ] Telefon/Siri kesintisi ve kulaklık çıkarıldığında oynatma duraklar; kesinti bitince kendiliğinden devam etmez.
- [ ] İnternet kesilip geri geldiğinde veya URL süresi dolduğunda anlaşılır hata/otomatik yenileme davranışı görülür.
- [ ] Gezinme, arama, abonelikler, Google oturumu ve son sayfa hafızası (mevcut özellikler) bozulmadan çalışır.
- [ ] XcodeGen + `xcodebuild` imzasız IPA derlemesi yeni dosyalarla başarılı olur; pod/SPM bağımlılığı yoktur.

---

## 9. Sonuç ve Karar Önerisi

1. **Mevcut web oynatıcı yolunu bu özellik için zorlamayın.** iOS 12 WebKit'te YouTube'un çok dilli ses menüsü güvenilir şekilde elde edilemez; enjeksiyon kırılgandır.
2. **Hibrit modeli (Seçenek 2) uygulayın:** Arayüz `WKWebView`'de kalır; videolar InnerTube `adaptiveFormats` + çift AVPlayer ile yerel oynatılır. Canlı test, ihtiyaç duyulan tüm verilerin (9 ses parçası, H.264 video, doğrudan çalışan URL'ler) bugün mevcut olduğunu doğruladı.
3. **HLS'e v1'de bağlanmayın;** test edilen yanıtta `hlsManifestUrl` yok. `adaptiveFormats` yolunu birincil yapın, HLS'yi ileride eklenebilecek opsiyonel bir sağlayıcı olarak tasarlayın.
4. **Depo geçmişindeki `79ac669` commit'indeki `YouTubeStreamService` ve `YouTubeNativePlayerViewController` kodunu başlangıç iskeleti olarak kullanın;** arka planda ses çalma davranışını mevcut ürün kararına göre kaldırın, hata yönetimi ve istemci yedeklemesini güçlendirin.
5. **Belgeleri güncelleyin:** `README.md`, `project.yml` yorumları ve `archive/docs/YouTubeLite-oynatma-analizi-2026.md` içindeki "progressive itag 18" / "HLS ana yol" ifadeleri, cihaz doğrulaması sonrası canlı bulgularla uyumlu hale getirilmelidir.
