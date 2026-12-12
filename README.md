# YouTube Lite — iOS 12+ (iPad)

Bu depo, bağımsız **YouTube Lite** iPad uygulamasının **iOS** kaynaklarıdır. Video, YouTube'un kendi mobil web oynatıcısıyla `WKWebView` içinde oynar; ağır video motoru (VLC/FFmpeg) gömülmez. Yalnızca çoklu ses parçası seçiminde iki akışlı yerel AVPlayer devreye girer.

- Paket kimliği: `com.hamzaozcan.youtubelite`
- Sürüm: `1.0 (1)`
- Minimum iOS: **12.0**, yalnızca **iPad**

## Köken

Ana `iptv-lite` projesinden ayrıştırılmıştır:
- `YouTubeLite/` — derlenen ana hedefin kaynakları
- `YouTubeLite-iOS12/` — iOS 12'ye özel deneysel sürümün kaynakları (referans)
- `IPTVLite/Theme.swift`, `IPTVLite/YouTubeStreamService.swift`, `IPTVLite/YouTubeNativePlayerViewController.swift` — YouTubeLite hedefinin ortak kullandığı dosyalar

`project.yml` yalnızca `YouTubeLite` hedefini tanımlar.

## Yapı

```
.
├─ project.yml              # XcodeGen tanımı (yalnızca YouTubeLite hedefi, iOS 12)
├─ Podfile                  # Bağımlılık yok (VLC/FFmpeg gömülmez)
├─ YouTubeLite/             # Ana hedef kaynakları
├─ YouTubeLite-iOS12/       # iOS 12 özel sürüm kaynakları (referans)
├─ IPTVLite/                # Ortak kullanılan 3 Swift dosyası
└─ docs/                    # YouTubeLite ve iOS 12 README belgeleri
```

## Derleme (macOS)

```bash
brew install xcodegen cocoapods
xcodegen generate --spec project.yml
pod install
open YouTubeLite.xcworkspace
```

Xcode'da **YouTubeLite** scheme'ini seçip çalıştırın. iOS 12 çoklu ses için `YOUTUBELITE_ENABLE_MSE` derleme koşulu `project.yml` içinde açıktır (özel WebKit API'si; App Store derlemesinde kaldırın).

## Not

`YouTubeLite-iOS12/` altındaki sürüm ayrı bir deneysel varyanttır; ana derleme `YouTubeLite` hedefidir. Ayrıntılar: `docs/YouTubeLite-README.md`, `docs/README-iOS12.md`.

© 2026 Hamza Özcan.
