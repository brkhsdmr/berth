# Berth

**macOS ve Windows için pencerelerin ve sanal masaüstlerinin sabit yerleşimli genel görünümü.**

Mission Control ve Görev Görünümü her açılışta her şeyi yeniden dizer. Berth dizmez: her uygulamanın kendi yeri, yani *rıhtımı* vardır. Pencereleri canlı önizlemeleriyle hep orada görünür. Bir pencereyi aramadan, yerinden bulursun.

Ücretsiz ve açık kaynak (GPL-3.0). [English](README.md)

Özellikle Mac'inden Windows App ile bir Windows bilgisayarda çalışıyorsan ya da Mac'inde Windows klavyesi ve fare kullanıyorsan işine yarar: bkz. [Mac'ten Windows bilgisayarda çalışmak](#macten-windows-bilgisayarda-çalışmak) ve [Harici klavye ve fareler](#harici-klavye-ve-fareler).

![macOS'ta Berth: her uygulama kendi yerinde, canlı önizlemeler, üstte masaüstü şeridi (pencere içerikleri bu görüntü için yer tutucuyla değiştirildi)](docs/images/scene.jpg)

Tanıtım, macOS ve Windows (pencere içerikleri yer tutucuyla değiştirildi):

https://github.com/user-attachments/assets/bf3a8d2c-c039-401e-9e49-c861f7b6bb7f

## Özellikler

- **Sabit yerler.** Uygulamaları hücrelere sabitlersin (küçük, orta, büyük); yerleşim her açılışta aynıdır. Sabitlenmemiş uygulamalar altta bir sırada durur. Sabit uygulamaları sahnede hücreyi sürükleyerek sıralarsın; bir ayarı açarsan aşağı kaydırınca diğer uygulamaların pencereleri de listelenir.
- **Tüm masaüstleri bir arada.** Her sanal masaüstündeki ve tam ekrandaki pencereler, üstte masaüstü şeridiyle.
- **Arama.** Yazmaya başlayınca pencereler süzülür. Adı uyan uygulamalar, açık olmayanlar da dahil, arama kutusunun altında simge ızgarası olarak çıkar. Enter en iyi eşleşmeyi açar.
- **Klavye.** Oklar önizlemeler arasında gezer, Enter geçer, ⌘1…9 / Ctrl+1…9 o masaüstüne gider.
- **Önizlemede pencere eylemleri.** Sola ya da sağa yasla, ekranı kapla, küçült, kapat; macOS'ta diğer ekrana taşı.
- **Çalışma düzenleri.** Her pencerenin yerini (masaüstü, konum, boyut) kaydet, sonra kendi kısayoluyla geri yükle. Kapalı uygulamalar senin için açılır.
- **Açmanın birçok yolu.** Klavye kısayolu, sıcak köşe, menü çubuğu ya da tepsi simgesi, Mac trackpad'inde üç ya da dört parmakla kaydırma. Windows'ta üç parmak hareketini Berth kendisi tanır, Windows'un hareketini beklemez.
- **Bir uygulamanın pencereleri (Windows).** Üç parmakla aşağı kaydırınca ya da Ctrl+Alt+Shift+↓ ile öndeki uygulamanın tüm pencereleri büyük bir ızgarada görünür; Mac'teki App Exposé gibi.
- **Dock ve görev çubuğu önizlemeleri.** Bir simgenin üstüne gelince o uygulamanın tüm masaüstlerindeki pencereleri görünür.
- **Her ekranda bir Dock (macOS, isteğe bağlı).** Her monitör, seçtiğin kenarda kendi Dock'unu alır ve orada penceresi olan uygulamaları gösterir. Bkz. [aşağısı](#her-ekranda-bir-dock).
- **Her seferinde tek ekran (macOS).** Birden çok monitörde sahne, arama ve önizlemeler yalnızca çalıştığın ekranın pencerelerini gösterir; kapatınca hepsi görünür.
- **Yan yana pencerelerin yerini değiştirme (macOS).** Tek tuş ekranın sol ve sağ yarısını, üst üste duran pencerelerle birlikte değiştirir; başka bir tuş bir taraftaki pencereler arasında gezer.
- **Kapak kapalıyken çalışmaya devam (macOS, isteğe bağlı).** MacBook pildeyken, monitörlü ya da monitörsüz, kapağı kapalı uyanık kalır; işin bitince menü çubuğundan uyutursun.
- **Mac ↔ Windows köprüsü.** Microsoft'un Windows App'i (Uzak Masaüstü) ile bir Windows bilgisayara bağlıyken Mac trackpad'inde yukarı kaydırmak o bilgisayardaki Berth'i açar, aşağı kaydırmak oradaki öndeki uygulamanın pencerelerini gösterir. Bir Mac'e birden çok bilgisayar bağlanabilir.
- **İvmesiz fare (macOS, isteğe bağlı).** macOS bir farenin hızını ivme eğrisine bağlar. Berth eğriyi kapatır, her harici fareye 1–20 arası tek bir hız verir; elin aynı hareketi hep aynı mesafeye gider. macOS'un kendi ayarlarını yok sayan Bluetooth LE farelerde de çalışır.
- **Trackpad hareketleri tek tabloda (macOS).** Üç ve dört parmakla yukarı ve aşağı kaydırmanın ne yapacağını seçersin: Berth sahnesi, Mission Control, App Exposé ya da hiçbir şey. macOS'un kendi ayarı da buna göre güncellenir, Sistem Ayarları'nın gösteremediği birleşimler dahil.
- **Windows'a yakın niteleme tuşları (macOS).** Dahili klavye için tek düğme (Kontrol → Dünya, Komut → Kontrol, Dünya → Komut), her Windows klavyesi için bir düğme (Ctrl → ⌘, Windows → ⌥, Alt → ⌃); macOS'un kendi Niteleme Tuşları ayarına yazılır. İstersen Windows App öndeyken kalkar, uzak bilgisayarda Ctrl yine Ctrl olur.
- **Kenar geçişi (macOS, isteğe bağlı).** İmleci ekranın sol ya da sağ kenarına dayayınca bir masaüstü o yana geçilir; istersen yalnızca seçtiğin niteleme tuşu basılıyken.
- **Windows gibi fare tekerleği (macOS, isteğe bağlı).** macOS'un ivmeli tekerleği yerine her çentik kısa ve yumuşak bir kaymayla sabit sayıda satır kaydırır (varsayılan 3), hızlı çevirince daha uzağa gider; trackpad değişmez.
- **Tam ekranda Windows App'e karışılmaz (macOS).** Tam ekran uzak masaüstünün üstüne macOS'un Dock'u ve menü çubuğu inmez, sıcak köşe yine Berth'i açar. Bkz. [aşağısı](#macten-windows-bilgisayarda-çalışmak).
- **Gizlilik.** Hesap yok, analiz yok. Mac–Windows köprüsünü açmadıkça ağ bağlantısı da yok. Bkz. [gizlilik](store/privacy.md).

<table><tr>
<td width="62%"><img src="docs/images/search.jpg" alt="Yazınca pencereler süzülür, adı uyan uygulamalar açık olmayanlar dahil simge ızgarasında görünür"></td>
<td><img src="docs/images/dock-preview.png" alt="Dock simgesinin üstüne gelince uygulamanın tüm masaüstlerindeki pencereleri"></td>
</tr></table>

### Dock önizlemeleri

Dock'taki bir simgenin üstüne gelince o uygulamanın tüm masaüstlerindeki ve tam ekran alanlarındaki pencereleri görünür; birine tıklayınca oraya geçersin. Önizlemede uygulamayı gizleme, kapatma ve sağ tık menüsüne gitmeden Dock'tan çıkarma düğmeleri de var. Tam ekran uygulamalarda da çalışır: imleci ekran kenarına götürünce Dock kayarak gelir, önizlemeler de onunla birlikte.

<table><tr>
<td><img src="docs/images/dock-desktop.png" alt="Dock'ta Chrome'un üstüne gelince masaüstündeki ve tam ekrandaki pencereleri"></td>
<td><img src="docs/images/dock-fullscreen.png" alt="Tam ekran bir uygulamada Dock kenardan gelir, önizleme yine açılır"></td>
</tr><tr>
<td align="center">Masaüstünde</td>
<td align="center">Tam ekran bir uygulamada</td>
</tr></table>

### Her ekranda bir Dock

macOS'ta tek bir Dock var; ekranlar arasında dolaşıyor ve başka bir ekrana komşu kenarda duramıyor. Berth onun yerine her monitöre kendi Dock'unu çizebilir:

- **Sabitler ana ekranda, açık pencereler her yerde.** Öbür ekranlar yalnızca orada penceresi olan uygulamaları listeler; nokta, bu ekranda pencere olduğunu gösterir.
- **Tıklama o ekranda kalır.** O ekrandaki pencereyi öne alır, uygulamanın öbür pencerelerine dokunmaz; pencere yoksa orada yeni bir tane açar.
- **Pencereler üstünde biter.** Büyütülen ve yaslanan pencereler kısaltılır, Dock'un arkasında bir şey kalmaz.
- **Alıştığın öbür şeyler:** üzerine gelince önizleme, bildirim rozetleri, uygulamanın pencerelerini listeleyen sağ tık menüsü, sürükleyerek sıralama, simgeyi dışarı bırakarak çıkarma.

![İki ekranda Berth Dock'u: ana ekranda sabit ve açık uygulamalar, ikincide yalnızca orada penceresi olanlar; her biri kendi ekranındaki Chrome pencerelerini önizliyor (pencere içerikleri yer tutucu)](docs/images/berth-dock.png)

Açıkken macOS'un Dock'u gizlenir; Berth'ten çıkınca, Berth çökerse de birkaç saniye içinde geri gelir. Ayarlar > Dock ve ekranlar'dan açılır.

<details>
<summary>Daha fazla görüntü: ayarlar</summary>

| | |
|---|---|
| ![Açılış: kısayol, trackpad hareketi, sıcak köşe](docs/images/settings-opening.png) | ![Dock ve ekranlar: her ekranda bir Dock](docs/images/settings-dock.png) |
| ![Yan yana pencereler](docs/images/settings-side-by-side.png) | ![Sabit uygulamalar](docs/images/settings-pinned.png) |
| ![Çalışma düzenleri](docs/images/settings-layouts.png) | ![Windows bağlantısı](docs/images/settings-windows.png) |
| ![Trackpad hareketleri](docs/images/settings-trackpad.png) | ![Fare ve klavye](docs/images/settings-mouse.png) |
| ![Kapak ve uyku](docs/images/settings-sleep.png) | ![Genel](docs/images/settings-general.png) |
| ![İzinler](docs/images/settings-permissions.png) |   |

</details>

### Windows'ta

Windows 11'de aynı sahne: canlı DWM önizlemeleri, sanal masaüstü şeridi ve kurulu uygulamalar için simge ızgarası.

> **Not:** Windows sürümü çalışıyor ama Mac sürümünden ağır: sahneyi açmak ve aramak, özellikle çok pencere açıkken yavaş hissettirebilir. Şimdilik ağırlık Mac sürümünde; Windows'ta Berth en çok Mac köprüsünün öbür ucu olarak işe yarar.

![Windows 11'de Berth: sabit hücrelerde uygulamalar, açık olmayanlar boş yer olarak (pencere içerikleri bu görüntü için yer tutucuyla değiştirildi)](docs/images/windows-scene.jpg)

![“note” yazınca Not Defteri penceresi öne çıkar, adı uyan kurulu uygulamalar listelenir](docs/images/windows-search.jpg)

<details>
<summary>Daha fazla görüntü: Windows ayarları</summary>

| | |
|---|---|
| ![Açılış](docs/images/windows-settings-opening.png) | ![Sabit uygulamalar](docs/images/windows-settings-pinned.png) |
| ![Çalışma düzenleri](docs/images/windows-settings-layouts.png) | ![Mac bağlantısı](docs/images/windows-settings-mac.png) |
| ![Genel](docs/images/windows-settings-general.png) | |

</details>

## Mac'ten Windows bilgisayarda çalışmak

Günün Microsoft'un Windows App'inde (Uzak Masaüstü) geçiyorsa Mac çoğu zaman ayağına dolanır: Dock ve menü çubuğu uzak masaüstünün üstüne iner, kısayollar yanlış tuşlara düşer, Mac hareketleri pencerede kalır. Berth bunları düzeltir. Hepsi isteğe bağlı, Ayarlar'dan kapatılabilir.

- **Kenarlar Windows'un.** Tam ekranda imleç alt ya da üst kenara değince macOS'un Dock'u ve menü çubuğu inmez, Berth'ün Dock şeridi de çıkmaz. Köşeler serbest kalır, sıcak köşen çalışmaya devam eder.
- **Berth uzak masaüstünün üstünde açılır.** Windows App tam ekrandayken ve klavyeyi tutarken bile sıcak köşe ya da kısayol Mac'in sahnesini açar. Berth klavyeyi ödünç alır, bir pencere seçince geri verir.
- **Hareketler bilgisayara ulaşır.** Bilgisayarda da Berth çalışıyorsa Mac trackpad'inde yukarı kaydırmak oradaki Berth'i açar, aşağı kaydırmak oradaki öndeki uygulamanın pencerelerini gösterir. Bir Mac'e birden çok bilgisayar bağlanabilir.
- **Tuşlar iki tarafta da üstünde yazdığı gibi.** Mac'te Windows klavyesi Mac dizilimine geçer (Ctrl → ⌘, Windows → ⌥, Alt → ⌃), Ctrl+C ve Ctrl+V parmağının alıştığı yerde olur. Windows App öndeyken eşleme kalkar, her tuş Windows'a kendi adıyla gider.
- **Fare tekerleğine dokunulmaz.** Windows App'te Windows zaten kendi ayarıyla kaydırır.

## Harici klavye ve fareler

macOS, Apple'ın kendi trackpad'i ve klavyelerine göre ayarlı. Birçok başka fare ve klavye kutudan çıktığı haliyle yavaş ya da tuhaf hissettirir; macOS'un bazı ayarları Bluetooth LE aygıtlara hiç ulaşmaz. Berth boşlukları doldurur:

- **Her fareye tek bir hız, ivme yok.** Windows'taki gibi 1–20 arası bir kaydırıcı. macOS bu değeri fare yeniden bağlanınca ve uyanınca sıfırlar; Berth bir saniye içinde geri yazar.
- **Yetişen bir tekerlek.** Her çentik Windows'taki gibi sabit bir mesafeyi kısa ve yumuşak bir kaymayla kaydırır; hızlı çevirince dört kata kadar uzağa gider, tekerleği tekrar tekrar çevirmen gerekmez. Trackpad ve Magic Mouse değişmez.
- **fn'siz medya tuşları** desteklenen klavyelerde (şimdilik Microsoft Designer Compact Keyboard): Mac'te ses ve oynat/duraklat doğrudan çalışır, Windows App'te F tuşları F tuşu kalır (örneğin SQL Server Management Studio'da F5).
- **Windows klavyesine Mac dizilimi.** macOS'un kendi Niteleme Tuşları ayarına yazılır ve Bluetooth LE klavyelere de uygulanır (Microsoft Designer Compact Keyboard ile denendi); macOS bu ayarı onlarda ancak klavye yeniden bağlanınca alıyor.
- **Kenar geçişi.** İmleci ekranın sol ya da sağ kenarına dayayınca bir masaüstü o yana geçilir; farede olmayan kaydırma hareketinin yerini tutar.

## Gereksinimler

| | macOS | Windows |
|---|---|---|
| Sürüm | macOS 14 ve sonrası | Windows 11 |
| İzinler | Erişilebilirlik (pencereye geçme, taşıma); Ekran Kaydı isteğe bağlı (canlı önizlemeler) | yok |
| Arayüz | Türkçe ve İngilizce | Türkçe ve İngilizce |

## Kurulum

İmzalı indirmeler [Releases](https://github.com/brkhsdmr/berth/releases) sayfasında, Windows sürümü Microsoft Store'da olacak. O zamana kadar kaynaktan derlenir.

### macOS

```bash
./Scripts/make-app.sh release    # derler, Apple Development kimliğinle imzalar, /Applications'a kurar
swift test                       # çekirdek yerleşim testleri
```

⌥⇧Space ya da menü çubuğu simgesiyle açılır.

### Windows

Visual Studio 2022 ya da sonrası, "Desktop development with C++" iş yüküyle (Build Tools yeterli).

```powershell
windows\scripts\build.ps1 Release
windows\scripts\install.ps1
```

Alt+Shift+Space ya da tepsi simgesiyle açılır.

## Nasıl çalışır

Berth iki platformda da yerel: macOS'ta Swift ve AppKit ile Core Animation, Windows'ta C++ ve Win32 ile Direct2D ve DWM önizlemeleri. Yerleşim kuralları (hücre yerleşimi, yığınlar, arama sıralaması, düzen eşleştirme), iki tarafta da birim testleri olan platformdan bağımsız bir çekirdekte durur: `Sources/BerthCore` ve `windows/src/core`.

Berth'in yaptıklarının bir kısmının resmi bir arayüzü yok; belgelenmemiş sistem arayüzlerine dayanıyor. Bunlar ayrı tutulur, çalışma anında aranır ve bozulursa sessizce devre dışı kalır:

- **macOS:** alanların listesi ve hangi pencerenin nerede olduğu için SkyLight, üç parmağı dört parmaktan ayırmak için MultitouchSupport. Bir güncelleme bunları kaldırırsa masaüstü şeridi ya da parmak ayrımı çalışmaz, uygulamanın geri kalanı çalışır. Ayarlar > İzinler bir uyumluluk denetimi gösterir.
- **Windows:** iç sanal masaüstü arayüzü (`IVirtualDesktopManagerInternal`); kimlikleri Windows sürümleri arasında değişir.

Her kararın arkasındaki ölçümlerle mühendislik notları [docs/mac-notes.md](docs/mac-notes.md) ve [docs/windows-notes.md](docs/windows-notes.md) dosyalarında. Sürüm çıkarma adımları [docs/distribution.md](docs/distribution.md) dosyasında.

## Hakkında

[Burak Hasdemir](https://github.com/brkhsdmr) tarafından geliştirildi. Berth'i ben tasarladım ve yönettim; kodu, Anthropic'in yapay zekâ kodlama yardımcısı [Claude](https://claude.com/claude-code) ile yazdık. Fikirlerin, ölçümlerin ve gerçek makinelerde yapılan denemelerin uzun bir alışverişiyle ortaya çıktı.

Hata bildirimleri ve katkılar memnuniyetle karşılanır.

## Lisans

[GPL-3.0](LICENSE). Berth'i kullanmakta, incelemekte, değiştirmekte ve paylaşmakta özgürsün; değiştirilmiş bir sürümü dağıtırsan kaynağı aynı lisansla açık kalmalı.

"Mission Control", Apple Inc.'in markasıdır. Berth'in Apple ya da Microsoft ile bir bağlantısı yoktur.
