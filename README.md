# YouTube Lite — iOS 12+ (iPad)

iPad için hazırlanmış hafif bir YouTube uygulaması:

- **Gezinme ve oturum:** YouTube'un mobil sitesi (`m.youtube.com`) `WKWebView`
  içinde açılır. Arama, ana sayfa, abonelikler ve **Google hesabıyla oturum
  açma** bu ekrandadır. Çerezler kalıcıdır; uygulama kapanıp açılsa da oturum
  korunur.
- **Oynatma:** Bir video sayfası açıldığı anda video kimliği yakalanır, akışlar
  `YouTubeStreamService` ile çözülür ve video **yerel `AVPlayer`** oynatıcısında
  açılır. Web oynatıcı kullanılmaz; iOS 12'deki siyah ekran sorunu yaşanmaz.
- **Ses dili:** Yerel oynatıcıdaki **Ses** menüsünden tüm dublaj dilleri
  seçilebilir; seçim, konum korunarak anında uygulanır.

Ağır bir video motoru (VLC/FFmpeg) gömülmez, üçüncü taraf bağımlılık yoktur.

- Paket kimliği: `com.hamzaozcan.youtubelite`
- Sürüm: `1.0 (1)`
- Minimum iOS: **12.0**, yalnızca **iPad**
- Bağımlılık: yok (CocoaPods/SPM paketi gerekmez)

## Özellikler

- YouTube mobil sitesinde gezinme: arama, ana sayfa, abonelikler, geçmiş.
- Google hesabıyla oturum açma; oturum çerezleri cihazda saklanır.
- Video sayfası (`/watch`, `/shorts`, `/embed`, `/live`) algılanınca otomatik
  yerel oynatıcı; web oynatıcı devre dışı.
- **Ses dili seçimi**: oynatıcıdaki **Ses** menüsü tüm dublaj parçalarını
  listeler; seçim oynatma konumu korunarak uygulanır.
- Görüntü sessiz video akışından, seçilen dil ayrı ses akışından oynar; iki saat
  düzenli olarak hizalanır (drift düzeltmesi).
- Oynat/duraklat, ileri-geri sarma, süre göstergesi, tam ekran.
- PiP (Picture in Picture) ve AirPlay.
- Arka planda ses devamı (`UIBackgroundModes = audio`).
- Telefon görüşmesi, Siri ve kulaklık çıkarılmasında otomatik duraklatma.
- Araç çubuğu: geri / ileri / ana sayfa / yenile / **panodaki bağlantıyı aç** /
  paylaş.
- Son ziyaret edilen YouTube sayfasını hatırlama (izleme sayfaları hariç).
- Video akışı yüklenemezse açık hata; ses akışı yüklenemezse video **sessiz de
  olsa oynamaya devam eder**.
- Koyu tema, Türkçe arayüz.

## Nasıl çalışır?

1. Uygulama `m.youtube.com` ana sayfasını yükler.
2. Kullanıcı arar / gezinir / isterse oturum açar.
3. Bir videoya dokunulduğunda YouTube SPA adresi değiştirir; enjekte edilen
   köprü (`yt-navigate-finish` + URL kontrolü) video kimliğini yakalar.
4. `YouTubeStreamService` InnerTube üzerinden video + ses akışlarını alır.
5. `YouTubeNativePlayerViewController` görüntüyü sessiz video akışından, sesi
   seçilen dilden çalar. Kapatınca tarayıcı sonuç sayfasına döner.
6. Doğrudan bağlantı için araç çubuğundaki **Yapıştır** düğmesi kullanılabilir.

## Proje yapısı

```text
.
├─ project.yml              # XcodeGen tanımı (tek hedef: YouTubeLite, iOS 12)
├─ Podfile                  # Bağımlılık yok (pod install uyumluluğu için)
├─ .github/workflows/       # GitHub Actions: imzasız IPA derleme
├─ YouTubeLite/             # Hedef kaynakları
│  ├─ AppDelegate.swift                  # Giriş, pencere, ses oturumu
│  ├─ YouTubePlayerViewController.swift  # YouTube tarayıcısı + video yakalama
│  ├─ Info.plist                         # iOS 12 + iPad yapılandırması
│  ├─ LaunchScreen.storyboard
│  └─ Assets.xcassets/AppIcon.appiconset
├─ IPTVLite/                # Ortak kullanılan 3 Swift dosyası
│  ├─ Theme.swift                        # Renkler, yazı tipleri, uzantılar
│  ├─ YouTubeStreamService.swift         # Innertube ses/video akış çözümleyici
│  └─ YouTubeNativePlayerViewController.swift # İki akışlı AVPlayer
└─ docs/YouTubeLite-README.md
```

## Derleme (macOS)

Gereksinimler: macOS, Xcode 16.2 (önerilen), [XcodeGen](https://github.com/yonaskolb/XcodeGen)
ve [CocoaPods](https://cocoapods.org/).

```bash
brew install xcodegen cocoapods
xcodegen generate --spec project.yml
pod install
open YouTubeLite.xcworkspace
```

Xcode'da **YouTubeLite** scheme'ini seçin, *Signing & Capabilities* bölümünde
Team'inizi belirleyin ve iPad'de **Run** ile çalıştırın.

Komut satırından imzasız IPA:

```bash
xcodegen generate --spec project.yml
pod install
xcodebuild \
  -workspace YouTubeLite.xcworkspace \
  -scheme YouTubeLite \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath build \
  ARCHS=arm64 \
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
rağmen Google tarafından engellenirse:

1. Video bağlantısını YouTube uygulamasından/Safari'den **kopyalayın**,
2. uygulamadaki **Yapıştır** düğmesine basın.

Oynatma ve ses dili seçimi oturum gerektirmez.

## iOS 12 notları

- Uygulama WebKit'in özel/private API'sini kullanmaz; App Store derlemesi için
  ek derleme koşulu gerekmez. MSE etkinleştirilmez.
- Video ve ses ayrı HTTPS akışları olarak `AVPlayer` ile oynatılır.
- Çok dilli videolarda dublaj seçimi tamamen yerel oynatıcıda yapılır.

## Test kontrol listesi

- [ ] Uygulama açılışta YouTube ana sayfasını yükler.
- [ ] Arama yapılabilir ve sonuçlara gidilebilir.
- [ ] Bir videoya dokununca yerel oynatıcı açılır, video ve ses gelir.
- [ ] **Ses** menüsü çok sesli bir videoda (ör. `APaVrMMzoN8`) dilleri listeler.
- [ ] Dil değiştirilince video konumu korunur ve ses anında değişir.
- [ ] Oynatıcı kapatılınca YouTube sonuç sayfasına dönülür.
- [ ] Panodaki YouTube bağlantısı **Yapıştır** ile açılır.
- [ ] Google hesabıyla oturum açma denenir (Google kısıtlamasına bağlıdır).
- [ ] Home'a basınca ses arka planda devam eder.
- [ ] PiP ve AirPlay cihazda denenir.
- [ ] Ses akışı bozulduğunda video sessiz oynamaya devam eder.
- [ ] Geçersiz bağlantıda anlaşılır hata mesajı görünür.

## Bilinen sınırlar

- YouTube'un web arayüzü ve Innertube yanıtları Google tarafından
  değiştirilebilir; akış çözümleme bu değişikliklerden etkilenebilir.
- Google, gömülü tarayıcıda oturum açmayı engelleyebilir (yukarıya bakın).
- Uygulama içerik indirmez ve YouTube hesabı dışında kayıt tutmaz.
- Reklamlar web sayfasında gösterilir; uygulama reklam engellemez.

## Yasal not

YouTube Lite bağımsız bir istemcidir; Google/YouTube ile bağlantılı değildir.
Kullanım, YouTube Hizmet Şartları'na tabidir.

© 2026 Hamza Özcan.
