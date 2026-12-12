# YouTube Lite — iOS 12+ (iPad)

iPad için hazırlanmış hafif bir YouTube tarayıcısı:

- **Gezinme ve oturum:** YouTube'un mobil sitesi (`m.youtube.com`) `WKWebView`
  içinde açılır. Arama, ana sayfa, abonelikler ve **Google hesabıyla oturum
  açma** bu ekrandadır. Çerezler kalıcıdır; uygulama kapanıp açılsa da oturum
  korunur.
- **Oynatma:** Video, YouTube sayfasının **kendi web oynatıcısında** oynar.
  Uygulama ayrı bir yerel oynatıcı, akış çözümleyici veya ses dili menüsü
  içermez.
- **iOS 12 desteği:** MSE bilinçli olarak kapalıdır. YouTube bu durumda
  progressive H.264 (`itag 18`) akışı sunar; iPad bu akışı yerleşik olarak
  sorunsuz oynatır. MSE zorlandığında iOS 12 WebKit adaptif akışı çözemediği
  için video takılıyordu.

Ağır bir video motoru (VLC/FFmpeg) gömülmez, üçüncü taraf bağımlılık yoktur.

- Paket kimliği: `com.hamzaozcan.youtubelite`
- Sürüm: `1.0 (1)`
- Minimum iOS: **12.0**, yalnızca **iPad**
- Bağımlılık: yok (CocoaPods/SPM paketi gerekmez)

## Özellikler

- YouTube mobil sitesinde gezinme: arama, ana sayfa, abonelikler, geçmiş.
- Google hesabıyla oturum açma; oturum çerezleri cihazda saklanır.
- Oynatma YouTube'un kendi web oynatıcısında; ek yerel oynatıcı yok.
- iOS 12 için MSE kapalı; video ve ses progressive H.264 akışıyla oynar.
- YouTube sayfasına hiçbir JavaScript/CSS enjekte edilmez; özgün görünüm korunur.
- Telefon görüşmesi, Siri ve kulaklık çıkarılmasında otomatik duraklatma.
- **Arka planda ses çalınmaz:** arka plan ses modu yoktur; uygulama arka plana
  geçince medya duraklatılır ve ses oturumu kapatılır.
- Araç çubuğu: geri / ileri / ana sayfa / yenile / paylaş.
- Son ziyaret edilen YouTube sayfasını hatırlama.
- Sayfa yüklenemezse açık hata ekranı ve yeniden deneme.
- Koyu tema, Türkçe arayüz.

## Nasıl çalışır?

1. Uygulama `m.youtube.com` ana sayfasını yükler.
2. Kullanıcı arar / gezinir / isterse oturum açar.
3. Bir videoya dokunulduğunda YouTube'un kendi web oynatıcısı açılır.
4. iOS 12'de MSE kapatıldığı için YouTube progressive H.264 akışına düşer.
5. Uygulama sayfaya script enjekte etmez; YouTube'un kendi oynatıcısı ve
   görünümü olduğu gibi çalışır.
6. Uygulama arka plana geçtiğinde medya duraklatılır ve ses oturumu kapatılır;
   arka planda ses çalınmaz.

## Proje yapısı

```text
.
├─ project.yml              # XcodeGen tanımı (tek hedef: YouTubeLite, iOS 12)
├─ Podfile                  # Bağımlılık yok (pod install uyumluluğu için)
├─ .github/workflows/       # GitHub Actions: imzasız IPA derleme
├─ YouTubeLite/             # Hedef kaynakları
│  ├─ AppDelegate.swift                  # Giriş ve pencere
│  ├─ YouTubePlayerViewController.swift  # YouTube tarayıcısı (WKWebView)
│  ├─ Info.plist                         # iOS 12 + iPad yapılandırması
│  ├─ LaunchScreen.storyboard
│  └─ Assets.xcassets/AppIcon.appiconset
├─ IPTVLite/                # Ortak kullanılan tek Swift dosyası
│  └─ Theme.swift                        # Renkler, yazı tipleri, uzantılar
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
rağmen Google tarafından engellenirse oturum açma tamamlanmayabilir. Oynatma
oturum gerektirmez.

## iOS 12 notları

- Web oynatıcının iOS 12'de çalışması için **MSE açılmaz**. Aksine, MSE zorla
  açıldığında WebKit adaptif akışı çözemediği için video takılır. Progressive
  H.264 akışı (`itag 18`, genellikle 360p) kullanılır.
- Bu nedenle özel/private WebKit API'si kullanılmaz.
- Video ve ses, YouTube sayfasının oynatıcısı içinde HTTPS üzerinden oynar.
- Uygulama içerik indirmez.

## Test kontrol listesi

- [ ] Uygulama açılışta YouTube ana sayfasını yükler.
- [ ] Arama yapılabilir ve sonuçlara gidilebilir.
- [ ] Bir videoya dokununca YouTube'un kendi oynatıcısı açılır, video ve ses gelir.
- [ ] Oynatıcı tam ekran / ileri-geri sarma / duraklatma çalışır.
- [ ] Google hesabıyla oturum açma denenir (Google kısıtlamasına bağlıdır).
- [ ] Home'a basınca ses **kesilir** (arka planda ses çalmaz).
- [ ] Uygulamayı kapatınca arka planda ses/uygulama kalmaz.
- [ ] Sayfa yüklenemezse **Yeniden dene** çalışır.
- [ ] Geçersiz/bağlantı yok durumunda anlaşılır hata görünür.

## Bilinen sınırlar

- YouTube'un web arayüzü ve oynatıcısı Google tarafından değiştirilebilir.
- Google, gömülü tarayıcıda oturum açmayı engelleyebilir (yukarıya bakın).
- Progressive akış nedeniyle çözünürlük genellikle 360p ile sınırlıdır.
- Reklamlar web sayfasında gösterilir; uygulama reklam engellemez.

## Yasal not

YouTube Lite bağımsız bir istemcidir; Google/YouTube ile bağlantılı değildir.
Kullanım, YouTube Hizmet Şartları'na tabidir.

© 2026 Hamza Özcan.
