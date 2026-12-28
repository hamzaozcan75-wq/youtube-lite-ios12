# YouTube Lite — iOS 12+ (iPad)

iPad için hazırlanmış hafif bir YouTube tarayıcısı ve çok dilli ses parçası
seçimi destekleyen yerel oynatıcı:

- **Gezinme ve oturum:** YouTube'un mobil sitesi (`m.youtube.com`) `WKWebView`
  içinde açılır. Arama, ana sayfa, abonelikler ve **Google hesabıyla oturum
  açma** bu ekrandadır. Çerezler kalıcıdır; uygulama kapanıp açılsa da oturum
  korunur.
- **Oynatma:** Bir videoya dokunulduğunda video kimliği yakalanır ve oynatma
  yerel oynatıcıya devredilir. Uygulama, YouTube InnerTube `player`
  uç noktasından videonun **H.264 (`video/mp4`)** video akışını ve **AAC
  (`audio/mp4`)** ses parçalarını çözer; sessiz video `AVPlayer`'ı ile seçili
  ses `AVPlayer`'ını senkronize ederek oynatır.
- **Ses parçası seçimi:** Oynatıcıdaki **"Ses parçası"** menüsü videonun dil
  parçalarını (`audioIsDefault` varsayılan, `displayName` Türkçe) listeler.
  Oynatma sırasında dil değiştirilebilir; video baştan başlamaz, konum korunur.
- **iOS 12 desteği:** Web oynatıcıya bağımlı değildir; oynatma için MSE,
  WebM/Opus/VP9/AV1 veya özel WebKit API'si kullanılmaz. Yalnız iOS 12'de
  yerleşik H.264/AAC çözücüler kullanılır.

Ağır bir video motoru (VLC/FFmpeg) gömülmez, üçüncü taraf bağımlılık yoktur.

- Paket kimliği: `com.hamzaozcan.youtubelite`
- Sürüm: `1.0 (2)`
- Minimum iOS: **12.0**, yalnızca **iPad**
- Bağımlılık: yok (CocoaPods/SPM paketi gerekmez)

## Özellikler

- YouTube mobil sitesinde gezinme: arama, ana sayfa, abonelikler, geçmiş.
- Google hesabıyla oturum açma; oturum çerezleri cihazda saklanır.
- Video bağlantılarını yakalama: `/watch?v=…`, `/shorts/…`, `youtu.be/…` ve
  `t=…` başlangıç süresi (web sayfası SPA olduğu için minimal tıklama köprüsü
  ve `decidePolicyFor` birlikte kullanılır).
- Yerel oynatıcı: oynat/duraklat, ilerleme çubuğu ile arama, geçen/toplam süre,
  başlık, yükleme göstergesi, açık hata ekranı ve **Yeniden dene**.
- **Ses parçası menüsü:** birden çok dil/dublaj parçası arasında geçiş; seçili
  dil vurgulanır, varsayılan parça işaretlenir; son seçilen dil tercih olarak
  hatırlanır (o dil yoksa videonun varsayılanına dönülür).
- İki `AVPlayer` tek durum makinesiyle yönetilir: yükleme sırasında iki akış da
  hazır olmadan oynatma başlamaz; arama ve parça değişiminde iki saat birlikte
  hizalanır; oynatma sırasında drift eşikle düzeltilir.
- Hata kurtarma: `IOS` istemcisi başarısız olursa `ANDROID` yedeği; kısa
  bellek içi önbellek; oynatma 403/URL süresi dolma hatası verdiğinde önbelleği
  geçersiz kılıp akışı yeniden çözme ve kaldığı saniyeden devam etme.
- Telefon görüşmesi, Siri ve kulaklık çıkarılmasında otomatik duraklatma.
- **Arka planda ses çalınmaz:** arka plan ses modu yoktur; uygulama arka plana
  geçince medya duraklatılır ve ses oturumu kapatılır. Ön plana dönünce
  oynatma kendiliğinden başlamaz.
- PiP ve AirPlay bilinçli olarak kapalıdır.
- Araç çubuğu: geri / ileri / ana sayfa / yenile / paylaş.
- Son ziyaret edilen YouTube sayfasını hatırlama (video izleme URL'leri hariç).
- Sayfa yüklenemezse açık hata ekranı ve yeniden deneme.
- Koyu tema, Türkçe arayüz.

## Nasıl çalışır?

1. Uygulama `m.youtube.com` ana sayfasını `WKWebView` içinde yükler.
2. Kullanıcı arar / gezinir / isterse oturum açar.
3. Bir video bağlantısına tıklanınca minimal tıklama köprüsü (`a[href]`
   yakalama) veya `decidePolicyFor` video kimliğini yakalar. Sayfanın kendi
   oynatıcısı başlatılmaz; web medyası duraklatılır.
4. `YouTubeStreamService`, `https://www.youtube.com/youtubei/v1/player`
   uç noktasına `IOS` istemcisiyle istek atar; yanıt alınamazsa `ANDROID`
   istemcisini dener. `playabilityStatus` kontrol edilir.
5. `adaptiveFormats` içinden:
   - video için H.264 `video/mp4` (`avc1`); 720p (`itag 136`) öncelikli,
     sırasıyla 135/134/133/160, yedek 137 (1080p);
   - ses için AAC `audio/mp4` (`mp4a`), `itag 140` (128 kbps) öncelikli,
     yoksa 139; `audioTrack.id` ile dil parçaları gruplanır; `displayName` ve
     `audioIsDefault` alanları kullanılır.
   WebM/Opus/VP9/AV1 ve `url` alanı olmayan (`signatureCipher`) biçimler
   filtrelenir.
6. `YouTubeNativePlayerViewController` iki `AVPlayerItem` oluşturur (sessiz
   video + seçili ses). İkisi de `.readyToPlay` olunca başlangıç konumuna
   birlikte aranır ve birlikte başlatılır.
7. Oynatma sırasında 0,25 sn'lik zamanlayıcı ilerlemeyi, tampon göstergesini,
   öğe hatalarını ve drift'i izler. `|ses - video| > 0,45 sn` olduğunda geride
   kalan oynatıcı diğerinin saatine aranır (en fazla 1,5 sn'de bir).
8. Ses parçası değiştirilirken video duraklatılır, yeni ses akışı hazır olunca
   iki oynatıcı aynı konuma aranır ve (oynatıyorsa) birlikte devam eder.
   Yeni parça yüklenemezse önceki parçaya dönülür ve kullanıcıya bilgi verilir.
9. 403 / URL süresi dolması gibi oynatma hatalarında akış önbelleği temizlenir,
   video bir kez otomatik olarak yeniden çözülür ve kaldığı yerden devam eder.
   Tekrarlanan hata veya çözümleme hatasında hata ekranı ve **Yeniden dene**
   gösterilir.
10. Uygulama arka plana geçtiğinde, ses kesintisinde veya kulaklık
    çıkarıldığında hem yerel oynatıcı hem web medyası duraklatılır; arka planda
    ses oturumu kapatılır.

## Proje yapısı

```text
.
├─ project.yml              # XcodeGen tanımı (tek hedef: YouTubeLite, iOS 12)
├─ .github/workflows/       # GitHub Actions: imzasız IPA derleme
├─ YouTubeLite/             # Hedef kaynakları
│  ├─ AppDelegate.swift                      # Giriş ve pencere
│  ├─ YouTubePlayerViewController.swift      # WKWebView tarayıcı + video yakalama
│  ├─ YouTubeStreamService.swift             # InnerTube istemcisi + akış çözümleme
│  ├─ YouTubeNativePlayerViewController.swift# Çift AVPlayer + ses parçası menüsü
│  ├─ Info.plist                             # iOS 12 + iPad yapılandırması
│  ├─ LaunchScreen.storyboard
│  └─ Assets.xcassets/AppIcon.appiconset
├─ IPTVLite/                # Ortak kullanılan tek Swift dosyası
│  └─ Theme.swift                            # Renkler, yazı tipleri, uzantılar
├─ docs/
│  └─ YouTubeLite-ses-parcasi-secimi-onerisi-2026.md
└─ archive/                 # Derlemeye dahil olmayan eski/çoğaltılmış dosyalar
   └─ README.md             # Arşiv içeriği açıklaması
```

## Derleme (macOS)

Gereksinimler: macOS, Xcode 16.2 (önerilen) ve
[XcodeGen](https://github.com/yonaskolb/XcodeGen). Üçüncü taraf bağımlılık
yoktur; CocoaPods gerekmez.

```bash
brew install xcodegen
xcodegen generate --spec project.yml
open YouTubeLite.xcodeproj
```

Xcode'da **YouTubeLite** scheme'ini seçin, *Signing & Capabilities* bölümünde
Team'inizi belirleyin ve iPad'de **Run** ile çalıştırın.

Komut satırından imzasız IPA:

```bash
xcodegen generate --spec project.yml
xcodebuild \
  -project YouTubeLite.xcodeproj \
  -scheme YouTubeLite \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  ARCHS=arm64 \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build
```

IPA'yı Sideloadly ile kurabilirsiniz.

### GitHub Actions ile derleme

`.github/workflows/build-unsigned-ipa.yml` iş akışı, macOS runner üzerinde
XcodeGen ile projeyi üretip `xcodebuild` (imzasız) ile derler ve
`YouTubeLite-unsigned-ipa` artefaktını yükler. Actions sekmesinden **Run
workflow** ile veya `main` dalına push ile tetiklenir. (Public depolarda GitHub
Actions ücretsizdir; private depolarda macOS dakikaları kotaya tabidir.)

## Oturum açma hakkında

Google, gömülü tarayıcılarda (WKWebView) oturum açmayı zaman zaman
"Bu tarayıcı veya uygulama güvenli olmayabilir" diyerek engelleyebilir. Uygulama
Safari gibi görünen bir kullanıcı aracısı ve kalıcı çerez deposu kullanır; buna
rağmen Google tarafından engellenirse oturum açma tamamlanmayabilir. Oynatma
InnerTube akış çözümlemesiyle çalışır; çerez gerektiren özel/yaş kısıtlı
videolar için giriş gerekebilir.

## iOS 12 notları

- Oynatma web oynatıcıya bırakılmaz; bu nedenle MSE'ye ihtiyaç yoktur.
- Yalnızca iOS 12'nin yerleşik olarak çözebildiği H.264 `video/mp4` ve AAC
  `audio/mp4` akışları kullanılır. WebM/Opus/VP9/AV1 filtrelenir.
- PiP ve AirPlay API'leri kullanılmaz; ikisi de kapalıdır.
- Ses ve video `googlevideo.com` üzerinden HTTPS ile doğrudan oynatılır; ek ATS
  istisnası gerekmez (`Info.plist`'te yalnızca web içeriği istisnası vardır).
- Uygulama içerik indirmez.

## Test kontrol listesi

- [ ] Uygulama açılışta YouTube ana sayfasını yükler.
- [ ] Arama yapılabilir ve sonuçlara gidilebilir.
- [ ] Bir videoya dokununca yerel oynatıcı açılır; başlık ve süre doğru gelir.
- [ ] `DRGrTyG-gRY` için **Ses parçası** menüsünde 9 dil listelenir; varsayılan
      olarak **Türkçe** seçilidir.
- [ ] Oynatma sırasında **Japonca orijinal** ve diğer dillere geçişte konum
      korunur (±0,2 sn), video baştan başlamaz, aynı anda iki ses duyulmaz.
- [ ] Geçişten sonra 30 sn boyunca dudak senkronu kabul edilebilir seviyededir.
- [ ] İleri/geri sarma, duraklatma, devam etme parça değişiminden sonra da
      iki akışta tutarlı çalışır.
- [ ] Tek ses parçalı sıradan bir video sessizlik/siyah ekran olmadan açılır;
      ses parçası düğmesi devre dışı kalır.
- [ ] `t=…` parametreli bağlantı doğru saniyeden başlar.
- [ ] Google hesabıyla oturum açma denenir (Google kısıtlamasına bağlıdır).
- [ ] Home'a basınca ses **kesilir**; ön plana dönünce kendiliğinden başlamaz.
- [ ] Telefon/Siri kesintisi ve kulaklık çıkarıldığında oynatma duraklar;
      kesinti bitince kendiliğinden devam etmez.
- [ ] PiP ve AirPlay devre dışıdır.
- [ ] Sayfa/akış yüklenemezse açık hata ekranı ve **Yeniden dene** çalışır;
      Internet kesilip geldiğinde 403/URL hatası otomatik kurtarmayı dener.
- [ ] Son sayfa hafızası video izleme URL'sini kaydetmez; uygulama yeniden
      açılınca gezinme sayfasına döner.

## Bilinen sınırlar

- InnerTube istemci adları/sürümleri ve yanıt şeması Google tarafından
  değiştirilebilir; sabitler `YouTubeStreamService.swift` içinde tek yerde
  tutulur ve kırıldığında güncellenmelidir.
- Google, gömülü tarayıcıda oturum açmayı engelleyebilir (yukarıya bakın).
  Yaş kısıtlı, üyelik gerektiren veya oturum isteyen videolar çözümlenemeyebilir.
- Çözünürlük 720p (itag 136) ile sınırlı tutulur; 1080p yalnız 720p yoksa
  yedek olarak seçilir.
- Yerel oynatıcıda altyazı, oynatma listesi, canlı yayın, PiP, arka planda ses
  ve AirPlay yoktur.
- Reklam engelleme yoktur; web sayfasındaki reklamlar görünmeye devam eder.
- `youtube.com/live/…` bağlantıları v1'de web sayfasında açılmaya devam eder.

## Yasal not

YouTube Lite bağımsız bir istemcidir; Google/YouTube ile bağlantılı değildir.
Kullanım, YouTube Hizmet Şartları'na tabidir.

© 2026 Hamza Özcan.
