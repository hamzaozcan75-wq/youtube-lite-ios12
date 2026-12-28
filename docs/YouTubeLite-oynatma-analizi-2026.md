# YouTube Lite — Video Akış Analizi ve Öneri Raporu

*Tarih: 16 Aralık 2026 · Kapsam: iOS 12 hedefli YouTubeLite uygulamasının mevcut oynatma mimarisinin teşhisi ve güncel YouTube altyapısıyla uyumlu hale getirilmesi için seçenekler*

> **Güncelleme notu (28 Aralık 2026):** Bu rapordaki **HLS ana yol** önerisi
> canlı testle geçersiz kalmıştır. `DRGrTyG-gRY` için `IOS` ve `ANDROID`
> istemcilerinin `player` yanıtında `hlsManifestUrl` **yoktur**; buna karşılık
> `adaptiveFormats` içindeki doğrudan H.264 `video/mp4` ve AAC `audio/mp4`
> (çoklu `audioTrack`) URL'leri HTTP 206 ile oynatılabilmektedir. Uygulanan
> mimari bu nedenle **HLS değil, `adaptiveFormats` + iki `AVPlayer`** (sessiz
> video + seçili ses parçası) üzerinedir; "progressive itag 18" yolu da test
> edilen yanıtta boştu (`streamingData.formats` = 0). Güncel tasarım, canlı
> bulgular ve uygulama durumu için
> `docs/YouTubeLite-ses-parcasi-secimi-onerisi-2026.md` ile `README.md`'ye
> bakın. Bu belge yalnızca tarihsel teşhis ve seçenek karşılaştırması olarak
> korunmuştur; HLS'ye ilişkin bölümler (özellikle §6.1, §6.2, §7, §8, §9)
> geçersizdir. HLS ancak ileride `hlsManifestUrl` yeniden dönerse opsiyonel
> ikinci bir sağlayıcı olarak düşünülebilir.

---

## 1. Yönetici Özeti

Uygulama şu anda **hiçbir videonun oynatmamasının tek bir kök nedeni yoktur; üç ayrı katmanda eş zamanlı kırılma vardır**:

1. **Tarayıcı motoru katmanı:** YouTube'un güncel web JS paketleri, iOS 12 WebKit'in (Safari 12.1 motoru) çözümleyemediği modern ECMAScript sözdizimi (opsiyonel zincirleme `?.`, nullish birleştirme `??` vb.) içerir. Bunlar **çalışma anında polyfill edilemez**; motor sözdizimini ayrıştıramazsa betik hiç çalışmaz.
2. **Medya protokolü katmanı:** YouTube web oynatıcısı MSE (Media Source Extensions) + DASH/SABR üzerine kurulu. iOS 12 WebKit'te MSE yoktur. Raporda dayanılan "progressive H.264 (itag 18) fallback" yolu, YouTube'un web oynatıcısından **kaldırılmış durumdadır** (bkz. §4).
3. **Sunucu katmanı:** Google, Aralık 2025'te arka ucunu değiştirdi ve eski istemcilerifi cutsız kesti; web tarafında ise **SABR** (sunucu tarafı uyarlanabilir bit hızı) zorunlu hale gelmektedir. SABR'ı yalnız resmî istemciler çözebilir; **AVPlayer da, WebKit de SABR oynatamaz**.

**Sonuç:** "YouTube'un kendi web oynatıcısı iOS 12'de çalışsın" hedefi teknik olarak artık ulaşılamaz durumdadır. Video akışını geri getirmenin tek sürdürülebilir yolu, **oynatmayı web sayfasından alıp yerel `AVPlayer`'a taşımak ve akış URL'lerini YouTube'un InnerTube API'sinin hâlâ yaşayan istemcilerinden (öncelikle `ios` istemcisinin HLS manifestosu) almaktır.** Bu yol (a) iOS 12 donanımında yerleşik çalışır, (b) 2026 itibarıyla PO Token zorunluluğundan muaftır, (c) YouTube'un web JS'ine hiç bağlı değildir.

Önerilen model: **Hibrit** — arayüz (arama/ana sayfa/oturum) `WKWebView`'de kalmaya devam eder; bir videoya dokunulduğunda uygulama `videoId`'yi yakalar, InnerTube'dan HLS manifest alır ve `AVPlayerViewController` ile oynatır.

---

## 2. Mevcut Mimarinin Analizi

| Dosya / Bileşen | Ne yapıyor | Akışla ilişkisi |
|---|---|---|
| `YouTubeLite/YouTubePlayerViewController.swift` | `m.youtube.com`'u `WKWebView` içinde açar; Safari 12.1.2 UA spoof'u (`OS 12_5`, satır 50-51); MSE'ye müdahale yok; oynatma tamamen sayfanın kendi oynatıcısında | **Kırılmanın merkezi.** Sayfa + oynatıcı Google'ın kontrolünde; üç katmanın üçü de kırık |
| `decidePolicyFor` (satır 396-418) | Hedef çerçevesi olmayan açılışları aynı web view'a alır | Video URL'lerini yakalamak için **hazır kanca noktası** (Faz 1'de kullanılacak) |
| `pausePlayback` (satır 378-389) | `video,audio` elemanlarını duraklatır | Yerel oynatıcıya geçince AVPlayer için de gerekir |
| Ses oturumu yönetimi (satır 261-322) | `.playback` kategorisi, kesinti/kulaklık/arka plan duraklatma | İyi durumda; AVPlayer ile aynen korunabilir |
| `Info.plist` ATS | `NSAllowsArbitraryLoadsInWebContent` yalnızca WebKit içerik istisnası | `googlevideo.com` uçları HTTPS olduğu için yerel `URLSession`/`AVPlayer` için **ek ATS istisnası gerekmez** |
| `project.yml` | Tek hedef, bağımlılık yok, iOS 12.0, yalnız iPad | Önerilen çözüm bağımlılık eklemez; uyumlu |

Mimari gücü: dokunma ile başlatma, kalıcı çerez deposu, hata ekranları, son sayfa hafızası gibi parçalar sağlam. Zayıflık: **oynatmanın tek ayağının Google'a bırakılmış olması.** 2023-2026 arasında Google üç kez kırıcı değişiklik yaptı (progressive fallback'in daralması, eski istemci kesimi, SABR geçişi); uygulama buna karşı hiçbir soyutlama katmanı içermediği için tek değişiklikle tamamen sessizleşti.

---

## 3. Kök Neden Analizi — Neden "MSE'yi kapalı tut" Artık Yeterli Değil?

Eski strateji şuydu: iOS 12'de MSE olmadığı için YouTube progressive H.264 (`itag 18`) sunar, iPad bunu yerleşik oynatır. Bu zincirin üç halkası kırıldı:

1. **JS paketleri artık ayrıştırılamıyor.** Safari 12 motoru ES2017'ye kadar destekler. Güncel YouTube paketlerindeki sözdizimi (ES2020+) ilk ayrıştırma aşamasında `SyntaxError` üretir — bu, çalışma anında telafi edilemez (bkz. §6.4).
2. **Sunucu artık eski tarayıcıya "eski oynatıcı" sunmuyor.** Aralık 2025 arka uç değişikliğiyle Google, eski istemcilerin anlayamadığı veri formatına geçti; resmî iOS uygulamasında 20.23.3 ve altı sürümler ana akış/aramayı kaybetti (bkz. §4). Web oynatıcının eski-tarayıcı kod yolu fiilen emekli edildi.
3. **Progressive fallback kalktı, yerine SABR geldi.** `web` istemcisi artık yalnız SABR formatı döndürüyor (yt-dlp dokümantasyonu). SABR, tıpkı DASH gibi adaptif ama **kapalı protokoldür**; `AVPlayer` veya `WKWebView` tüketemez, yalnız resmî istemciler çözer.

UA spoof'u ("Safari gibi görün") bu üçünden hiçbirini çözmez: sunucunun verebileceği eski kod yolu yok oldu; modern UA verirsek motor yine yetmez.

---

## 4. Güncel Durum (2026) — Araştırma Bulgunları

- **Resmî uygulama yolu kapalı:** YouTube iOS uygulaması 20.22.1+ iOS 16 istiyor; ≤20.23.3 sürümleri Aralık 2025 arka uç değişikliğiyle işlevsiz kaldı. iOS 12 cihazlarına yeni sürüm kurulamaz.
- **Jailbreak topluluğu "YouTube Legacy" yamasıyla resmî uygulamayı eski iOS'larda ayakta tutuyor** — yöntem, InnerTube isteklerinde istemci sürümünü taklit etmek. Bu, InnerTube hattının hâlâ yaşadığının bağımsız kanıtı.
- **yt-dlp 2026 tablosu (PO Token zorunluluğu):**
  - `web`/`mweb`: GVS (medya akışı) için PO Token **zorunlu**; `web` yalnız SABR döndürüyor.
  - `tv`: PO Token gerekmiyor; ancak çerezsiz kullanımda bazı formatlar DRM'li olabiliyor.
  - `ios`: doğrudan HTTPS formatları için artık PO Token isteniyor; **fakat HLS (m3u8) formatları PO Token olmadan hâlâ çalışıyor** ("iOS HLS formats still work without PO Token" — yt-dlp #14123 notu). `tv_simply` istemcisi `ios`'un yerine varsayılanlara alındı.
  - `web_safari`: HLS manifest döndürüyor; HLS için PO Token gerekmiyor.
  - `android_vr`, `web_embedded`: PO Token gerektirmiyor (sırasıyla: çocuk içeriği yok; yalnız gömülebilir videolar).
- **SABR genişlemesi ana uzun vadeli tehdit:** Google tüm istemcileri SABR'a taşıyabilir. HLS manifest URL'leri imza/query parametreli olduğu için `AVPlayer` bugün doğrudan oynatabiliyor; bu muafiyet süresiz değil (bkz. §8).
- **Üçüncü taraf vekiller zayıfladı:** Invidious açık örnek sayısı onlarca iken ~3'e düştü, proje artık self-host öneriyor; Piped ~15 örnekle daha dayanıklı ama yine kırılgan (bkz. §6.5).
- **WKWebView'de Service Worker iOS 14+ sürümünde var;** iOS 12'de yok → JS'i araya girip dönüştürme (transpile) yolu teknik olarak imkânsız (bkz. §6.4).

---

## 5. Değerlendirilen Seçenekler — Karşılaştırma

| # | Seçenek | Efor | Hayat şansı (2026) | Uzun ömür | Bağımlılık | Not |
|---|---|---|---|---|---|---|
| 1 | **Hibrit: WebKit arayüz + InnerTube HLS + AVPlayer** | Orta (1-2 gün) | **Yüksek** | Orta-iyi (fazlar halinde savunulabilir) | Yok | **Önerilen** |
| 2 | Tam yerel uygulama (InnerTube UI + AVPlayer) | Yüksek (1-2 hafta+) | Yüksek | İyi | Yok | Seçenek 1 kırılırsa aşama 2 |
| 3 | `youtube-nocookie.com/embed/ID` iframe denemesi | Çok düşük (saatler) | **Düşük-belirsiz** | Kötü | Yok | Faz 0'da hızlı spike olarak test edilmeli |
| 4 | Invidious/Piped vekili (public örnek) | Düşük | Düşük (~3-15 örneğin hayatta kalması) | Kötü | Sunucu güveni | Önerilmez; self-host ise ayrı tartışma |
| 5 | JS polyfill / Service Worker ile transpile | Çok yüksek | **Sıfır** (SW yok, sözdizimi polyfill edilemez) | — | — | Teknik olarak imkânsız |
| 6 | Modern UA spoof | Çok düşük | Sıfır | — | — | Motor değişmiyor; daha hızlı kırılır |
| 7 | MobileVLCKit (VLC) gömme | Orta-yüksek | Orta (SABR'ı yine çözemez) | Orta | ~60 MB bağımlılık | Mevcut felsefeye aykırı; AVPlayer yeterli |

---

## 6. Önerilen Çözüm: Hibrit Model (Seçenek 1)

### 6.1 Mimari

```
WKWebView (arama, ana sayfa, abonelik, oturum — bugünkü gibi)
      │  kullanıcı videoya dokunur
      ▼
decidePolicyFor  →  /watch?v=… veya /shorts/… yakalanır, .cancel
      ▼
StreamProvider (protokol)  →  InnerTubePlayer  [POST /youtubei/v1/player]
      │   istemci zinciri: ios → tv → web_safari → android_vr → web_embedded
      ▼
streamingData.hlsManifestUrl  (yoksa progressive itag 18/22 URL'si)
      ▼
AVPlayerViewController (tam ekran, H.264/AAC — iOS 12'de donatılmış)
```

### 6.2 InnerTube isteği (özet)

```
POST https://www.youtube.com/youtubei/v1/player
Content-Type: application/json
User-Agent: <isteminin kendi UA'sı, örn. com.google.ios.youtube/19.x>

{
  "context": {
    "client": {
      "clientName": "IOS",
      "clientVersion": "19.45.4",
      "deviceModel": "iPad7,5",  ...
    }
  },
  "videoId": "VIDEO_ID",
  "contentCheckOk": true, "racyCheckOk": true
}
```

- Yanıttaki `streamingData.hlsManifestUrl` **imzalı** gelir: deciphering (`signatureCipher` çözme) veya `n` parametresi dönüşümü **gerekmez**. Bu, işin en kırılgan kısmını tamamen ortadan kaldırır.
- HLS manifestosu resmî iOS uygulamasının oynadığı ile aynıdır: H.264/AAC, AVPlayer'ın iOS 12'de yerleşik desteklediği format. Uyarlanabilir kalite (manifest içeriğine göre 360p-1080p) ve **alternatif ses dilleri** (EXT-X-MEDIA) beraberinde gelir.
- Yanıtta `playabilityStatus.status != OK` ise istemci zincirindeki bir sonraki istemciye düşülür; hepsi başarısızsa açık hata ekranı.
- İstemci adı/sürüm sabitleri ve gerekli başlıklar zamanla değişir; **yt-dlp'nin `youtube` extractor'ındaki `INNERTUBE_CLIENTS` tablosu referans alınmalı** (key parametresi günümüzde zorunlu değil).

### 6.3 Mevcut kodda dokunulacak yerler

1. `decidePolicyFor` (satır 396-418): `watch?v=` / `/shorts/` / `youtu.be` desenleri yakalanır → `.cancel` + yerel oynatıcı sun. (Bugünkü "hedef çerçevesi olmayanı aynı view'a al" davranışı korunur.)
2. Yeni `StreamProvider.swift`: istemci zinciri, 5 sn zaman aşımı, kısa önbellek (videoId → manifest, ~5 dk), 403/`LOGIN_REQUIRED` tespiti.
3. Yeni `NativePlayerViewController.swift` ya da doğrudan `AVPlayerViewController`: tam ekran; arka plana geçişte mevcut `pausePlayback` mantığına eklenir (AVPlayer'ı da duraklat).
4. Ses oturumu kodu **aynen kalır** (`.playback` kategorisi AVPlayer için de gereklidir; sessiz anahtarı sorununu aynı şekilde çözer).
5. `Info.plist`'e dokunulmaz: `googlevideo.com` HTTPS olduğu için ATS istisnası gerekmez.

### 6.4 Neden diğer yollar ölü (teknik gerekçeler)

- **JS transpile/Service Worker:** WKWebView'de Service Worker iOS 14+ (veya tarayıcı hak/XML `com.apple.developer.WebKit.ServiceWorkers`) gerektirir; iOS 12'de `navigator.serviceWorker` yoktur. Sözdizimi düzeyi özellikler (`?.`, `??`, sınıf alanları) polyfill ile telafi edilemez — ayrıştırma aşamasında düşer. A10 sınıfı çipte MB'larca JS'in Babel ile dönüştürülmesi pratik değildir.
- **SABR:** Kapalı, istemci tarafı uygulaması gerektiren protokoldür; dönen `streamingData` URL'leri sıradan HTTP akışı değildir. AVPlayer/VLC/FFmpeg tüketemez. Yalnız resmî istemcilerin kendi kütüphaneleri çözer.
- **İframe/embed yolu (Seçenek 3):** Denemesi bedava olduğu için Faz 0'da test edilmeli; ancak embed oynatıcısı da aynı MSE/SABR altyapısına bağlanmıştır ve modern JS ister. Beklenti: çalışmaz ya da rastgele kırılır.
- **Invidious/Piped (Seçenek 4):** 2026'da Google'ın IP düzeyinde engelleri karşısında açık örnek sayıları ~3 (Invidious) / ~15 (Piped) seviyesine indi; gizlilik/güven yükü (tüm trafiği örnek sahibinin sunucusundan geçirir) ve rastgele kesilmeler var. "Bağımlılık yok, sideload" felsefesine de aykırı. Yalnızca kullanıcı kendi sunucusunu çalıştırıyorsa **yedek sağlayıcı** olarak mantıklıdır (bkz. §8 soyutlama).

### 6.5 Seçenek 2'ye geçiş (tam yerel arayüz)

Web sayfası da bir gün InnerTube değişiklikleriyle tamamen yüklenemez olursa: `youtubei/v1/browse` (ana sayfa/abonelikler), `youtubei/v1/search` (arama) uçlarıyla tamamen yerel liste UI'ı. Oturum gerektiren akışlar için WKWebView'de Google girişi yapıp `SAPISID` çerezini okumak ve `Authorization: SAPISIDHASH` başlığıyla imzalamak gerekir (yt-dlp'nin çerez akışı referans). Efor yüksek; bu yüzden önce hibrit model önerilir.

---

## 7. Uygulama Yol Haritası

| Faz | İçerik | Efor | Çıktı |
|---|---|---|---|
| **0 — Teşhis + spike** (bugün yapılabilir) | (a) `WKScriptMessageHandler` ile `window.onerror`/console log yakalayarak sayfanın tam olarak nerede kırıldığını cihazda belgele; (b) tek dosyalık hızlı test: `AVPlayer`'a InnerTube `ios` istemcisiyle alınmış HLS manifest ver, oynuyor mu gör; (c) embed iframe denemesi | ~1 gün | Üç sorunun net yanıtı: sayfa hangi katmanda kırılıyor, HLS iOS 12'de oynuyor mu, embed yaşıyor mu |
| **1 — Hibrit oynatma** | §6.3'teki entegrasyon: videoId yakalama → InnerTube → AVPlayerViewController; arayüz WKWebView kalır | 1-2 gün | **Video tekrar oynar** (uyarlanabilir kalite, tam ekran, arama/ses dili AVPlayer kontrollerinden) |
| **2 — Sağlamlaştırma** | İstemci fallback zinciri, hata/403 ekranları, kısa manifest önbelleği, arka planda duraklatma AVPlayer'a genişletilir, mevcut test listesi güncellenir | 1-2 gün | Google'ın ilk dalga engellerine dayanıklılık |
| **3 — Opsiyonel derinleşme** | PiP (`allowsPictureInPictureMediaPlayback` — şu an bilinçli kapalı), arka planda ses (istek varsa `audio` arka plan modu), yerel abonelik listesi/arama, self-host Invidious/Piped yedek sağlayıcı | ihtiyaca göre | Özellik derinliği |

---

## 8. Riskler ve Azaltma

| Risk | Etki | Azaltma |
|---|---|---|
| HLS'in de PO Token'a bağlanması | Akış 403 döner | Çoklu istemci zinciri (`tv`, `web_safari`, `android_vr`, `web_embedded`); `StreamProvider` soyutlaması sayesinde tek dosyada düzeltme |
| SABR'ın tüm istemcilere genişlemesi | HLS kalkarsa AVPlayer çaresiz kalır | Uzun vadeli tehdit; o gün için Seçenek 2 + vekil sağlayıcı yedeği; rapor tarihi itibarıyla HLS yaşayan yol |
| İstemci sürüm sabitlerinin bayatlaması | `player` yanıtı bozulur | Sürüm bilgisi kod içi tek sabitte tutulur; kırılınca yt-dlp kaynak tablosundan güncellenir |
| Google bot tespiti (aynı IP'den yoğun istek) | Geçici 403/CAPTCHA | İstekler yalnız kullanıcı bir video açtığında yapılır (arka planda tarama yok); kısa önbellek; kaba retry-backoff |
| Hizmet Şartları | Resmî API değil | Kişisel/sideload kullanım; App Store dağıtımı yok; README'deki yasal nota bu çözüm için de aynı uyarı eklenir |

---

## 9. Sonuç

Mevcut "web oynatıcısına bırak" mimarisi, üç ayrı katmanın aynı anda kırılmasıyla işlevsizleşti ve Google'ın SABR yönü nedeniyle **geri dönüşü yoktur**. Raporun önerisi:

1. **Kısa vadeli kurtarma:** Hibrit model (Faz 1) — arayüz WebKit'te kalır, oynatma InnerTube HLS + AVPlayer'a taşınır. Bağımlılık eklenmez, iOS 12'de donatılmış kod yoludur, bugün yaşayan tek doğrudan akış hattıdır.
2. **Orta vadeli dayanıklılık:** İstemci fallback zinciri + `StreamProvider` soyutlaması (Faz 2).
3. **Uzun vadeli sigorta:** Tam yerel arayüz ve/veya self-host vekil sağlayıcı, yalnızca Google HLS hattını kapatırsa (Faz 3).

## Kaynaklar (araştırma, Aralık 2026)

- yt-dlp PO Token Guide ve `youtube` extractor istemci tablosu (`INNERTUBE_CLIENTS`); yt-dlp #14123 ("iOS HLS formats still work without PO Token").
- Aralık 2025 YouTube arka uç değişikliği ve eski uygulama sürümlerinin kesilmesi (onejailbreak.com iOS 15 kılavuzu; MacRumors forum kaydı — uygulama 20.22.1, iOS 16+).
- WKWebView Service Worker desteğinin iOS 14+ ile sınırlı olması (WebKit/Apple kayıtları; react-native-webview #1086; WebKit blog notu).
- Invidious/Piped açık örnek durumları 2026 (selfhosting.sh karşılaştırması; sumguy.com 2026 durumu).
- YouTube'un iOS 12 WebKit'te MSE bulunmaması ve uygulamanın README'sindeki itag 18 gözlemi (proje içi belgeler).
