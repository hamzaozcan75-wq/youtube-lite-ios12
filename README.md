# YouTube Lite — iOS 12+ (iPad)

iPad için hazırlanmış hafif bir YouTube oynatıcısı. Oynatma **tamamen yereldir**:
uygulama, girilen YouTube bağlantısını `YouTubeStreamService` ile çözer ve
görüntü + ses akışlarını `YouTubeNativePlayerViewController` (AVPlayer) ile
oynatır. Ağır bir video motoru (VLC/FFmpeg) gömülmez.

> Eski `WKWebView` tabanlı web oynatıcı **kaldırılmıştır**. iOS 12'de YouTube'un
> tarayıcı oynatıcısı güvenilir olmadığı için uygulama artık bağlantıyla
> çalışan bir başlatıcı + sağlam yerel oynatıcıdır.

- Paket kimliği: `com.hamzaozcan.youtubelite`
- Sürüm: `1.0 (1)`
- Minimum iOS: **12.0**, yalnızca **iPad**
- Bağımlılık: yok (CocoaPods/SPM paketi gerekmez)

## Özellikler

- YouTube bağlantısı veya 11 karakterlik video kimliği ile oynatma
  (`youtu.be/...`, `watch?v=...`, `shorts/...`, `embed/...`, `live/...`).
- Panodan tek dokunuşla yapıştırma ve son oynatılan videoyu hatırlama.
- 720p H.264 (itag 136) öncelikli video akışı; eski cihazlar için daha düşük
  çözünürlüklere otomatik geri düşme.
- **Ses dili seçimi**: oynatıcı içindeki **Ses** menüsü tüm dublaj parçalarını
  listeler; seçim oynatma konumu korunarak anında uygulanır.
- Görüntü sessiz video akışından, seçilen dil ayrı ses akışından oynar; iki saat
  düzenli olarak hizalanır (drift düzeltmesi).
- Oynat/duraklat, ileri-geri sarma, süre göstergesi ve tam ekran oynatıcı.
- PiP (Picture in Picture) ve AirPlay desteği.
- Arka planda ses devamı (`UIBackgroundModes = audio`); arka planda görüntü
  durur, ses devam eder, öne gelince iki akış yeniden hizalanır.
- Telefon görüşmesi, Siri ve kulaklık çıkarılmasında otomatik duraklatma.
- Koyu tema, Türkçe arayüz, anlaşılır hata mesajları:
  - video akışı yüklenemezse açık hata,
  - ses akışı yüklenemezse video **sessiz de olsa oynamaya devam eder**.

## Proje yapısı

```text
.
├─ project.yml              # XcodeGen tanımı (tek hedef: YouTubeLite, iOS 12)
├─ Podfile                  # Bağımlılık yok (pod install uyumluluğu için)
├─ YouTubeLite/             # Hedef kaynakları
│  ├─ AppDelegate.swift                  # Giriş, pencere, ses oturumu
│  ├─ YouTubePlayerViewController.swift  # Bağlantı girme / yapıştırma ekranı
│  ├─ Info.plist                         # iOS 12 + iPad yapılandırması
│  ├─ LaunchScreen.storyboard
│  └─ Assets.xcassets/AppIcon.appiconset
├─ IPTVLite/                # Ortak kullanılan 3 Swift dosyası
│  ├─ Theme.swift                        # Renkler, yazı tipleri, uzantılar
│  ├─ YouTubeStreamService.swift         # Innertube ses/video akış çözümleyici
│  └─ YouTubeNativePlayerViewController.swift # İki akışlı AVPlayer
└─ docs/YouTubeLite-README.md
```

`YouTubeLite` hedefi bu üç dosyayı IPTV Lite ile ortak kullanır; ayrı kopya
tutulmaz. Böylece YouTube tarafındaki düzeltmeler iki uygulamada aynı kalır.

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
  -derivedDataPath build-youtube \
  ARCHS=arm64 \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build
```

IPA'yı Sideloadly ile kurabilirsiniz.

### GitHub Actions ile derleme

`.github/workflows/build-unsigned-ipa.yml` iş akışı, macOS runner üzerinde XcodeGen ile
projeyi üretip `xcodebuild` (imzasız) ile derler ve `YouTubeLite-unsigned-ipa`
artefaktını yükler. Actions sekmesinden **Run workflow** ile veya `main` dalına push ile
tetiklenir. (Public depolarda GitHub Actions ücretsizdir; private depolarda macOS
dakikaları kotaya tabidir.)

## iOS 12 notları

- Uygulama, WebKit'e hiç bağlı değildir; özel/private WebKit API'si kullanmaz.
  Bu nedenle App Store derlemesi için ek bir derleme koşulu gerekmez.
- Video ve ses ayrı HTTPS akışları olarak `AVPlayer` ile oynatılır; iOS 12'de
  Media Source Extensions gerekmez.
- Çok dilli videolarda dublaj seçimi tamamen yerel oynatıcıda yapılır.

## Çoklu ses nasıl çalışır?

1. Video bağlantısı çözümlenir; `YouTubeStreamService` Innertube üzerinden
   video ve ses akışlarını alır.
2. Oynatıcı açılır; varsayılan ses parçasıyla başlar.
3. **Ses** düğmesine basıldığında tüm dublaj dilleri listelenir.
4. Seçim yapıldığında yeni ses akışı yüklenir ve mevcut görüntü konumuna
   hizalanarak oynatılır; video kaldığı yerden devam eder.

## Test kontrol listesi

- [ ] Bağlantı veya video kimliği girilince video oynar, ses gelir.
- [ ] **Ses** menüsü çok sesli bir videoda (ör. `APaVrMMzoN8`) dilleri listeler.
- [ ] Dil değiştirilince video konumu korunur ve ses anında değişir.
- [ ] Oynat/duraklat, sarma ve süre göstergesi çalışır.
- [ ] Home'a basınca ses arka planda devam eder; öne gelince görüntü senkronlanır.
- [ ] Telefon görüşmesi / Siri sırasında oynatma durur.
- [ ] PiP ve AirPlay cihazda denenir.
- [ ] Ses akışı bozulduğunda video sessiz oynamaya devam eder ve hata mesajı görünür.
- [ ] Geçersiz bağlantıda anlaşılır hata mesajı görünür.

## Bilinen sınırlar

- Uygulama artık YouTube'da gezinme/arama sunmaz; bağlantı veya video kimliği
  ile oynatır. (Web tarayıcı katmanı bilinçli olarak kaldırıldı.)
- YouTube Innertube yanıtları Google tarafından değiştirilebilir; akış
  çözümleme bu değişikliklerden etkilenebilir.
- Uygulama içerik indirmez, kayıt tutmaz ve YouTube hesabı istemez.
- Reklam gösterilmez; uygulama YouTube'un web oynatıcısını kullanmaz.

## Yasal not

YouTube Lite bağımsız bir istemcidir; Google/YouTube ile bağlantılı değildir.
Kullanım, YouTube Hizmet Şartları'na tabidir.

© 2026 Hamza Özcan.
