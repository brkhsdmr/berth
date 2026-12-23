# Berth, Windows 11: mühendislik notları

Mac sürümünün C++ karşılığı: Win32, DWM önizlemeleri, Direct2D. Çerçeve yok, tek `.exe`.

```powershell
windows\scripts\build.ps1
windows\scripts\install.ps1
```

Açmak için Alt+Shift+Space ya da tepsi simgesi. Kapatmak için Esc, boşluğa tıklama ya da aynı kısayol.

Sahnede: arama kutusuna tıklanır ya da yazılır (Ctrl+V yapıştırır); oklar önizlemeler arasında gezer, Enter seçilene geçer; Ctrl+1…9 o masaüstüne geçer. Şeritteki masaüstü kartları, o masaüstündeki pencerelerin DWM önizlemeleriyle kurulur. Birden çok ekranda, sahnenin ekranı dışındaki pencerenin rozetinde "Ekran N" yazar.

Tepsi menüsü > Çalışma düzenini kaydet / yükle / sil: tüm masaüstlerindeki pencerelerin masaüstü, yer, boyut ve küçültülme durumu `%APPDATA%\Berth\layouts.txt` dosyasına yazılır.

Mac'ten hareket: Ayarlar'a Mac'in adı ve Mac'teki eşleştirme kodu girilince uygulama Mac'e bağlanır (`remote.cpp`); Mac'te Windows App'te bu bilgisayar öndeyken yukarı kaydırma buradaki sahneyi açar. Bağlantıyı Windows açar, güvenlik duvarı kuralı gerekmez.

Dil: Türkçe ve İngilizce (`src/app/text.h`); Windows'un görüntü diline uyar, Ayarlar > Kullanım > Dil'den değişir.

Paketleme: `scripts\build.ps1 Release -Version 1.0.0` simge ve sürüm bilgisini gömer; `scripts\package.ps1` Inno Setup kurulumu ve Store için MSIX üretir (`build\dist`). Ayrıntı: `docs/distribution.md`.

Tepsi simgesine sağ tık > Ayarlar (ya da `Berth.exe --settings`): kısayolu açma/kapatma ve değiştirme, sıcak köşe ve bekleme süresi, görev çubuğu önizlemesi, oturum açılınca başlatma, sabit uygulamaların sırası ve boyutu. Ayarlar `%APPDATA%\Berth\settings.ini` dosyasında. Dokunmatik yüzey hareketlerini Berth kendisi tanır (aşağıdaki "Dokunmatik yüzey ve uygulama pencereleri" bölümü).

Sahnede: önizleme köşesinde sola/sağa yaslama, ekranı kapla, görev çubuğuna küçült ve kapat; önizlemeyi şeritte bir masaüstüne ya da "+" üzerine sürükleme; şeritteki masaüstünü sürükleyip sıralama; yazarak arama; hücreye sağ tıkla taşıma, boyut ve sabitleme.

## Yapı

- `windows/src/core`: yerleşim kuralları, platform bağımsız. `windows/tests/core_tests.cpp` Mac'te de derlenir.
- `windows/src/app/vdesktop`: belgesiz sanal masaüstü arayüzü, yalnızca burada. Kimlikler değişirse şerit kaybolur, uygulama çalışır.
- `windows/src/app/source`: pencere ve masaüstü listesi.
- `windows/src/app/gpu`: iki sahne penceresinin ortak ekran kartı aygıtı ve çizim yüzeyleri.
- `windows/src/app/main`: arka pencere zemini çizer ve önizlemeleri taşır, ön pencere önizlemelerin üstündeki öğeleri çizer ve fareyi alır.

## Sahnede kaydırma ve sıralama

Davranış Mac'teki gibidir (docs/mac-notes.md). Windows'a özgü olanlar:

- **Kırpma kaynaktan yapılır.** DWM önizlemesi pencerenin üstünde çizilir, Direct2D kırpması ona etki etmez. Yarım görünen önizlemenin kaynak dikdörtgeni kesilir, tamamen görünmeyen gizlenir (`placeThumbnail`).
- **Yerler iki uzayda.** `Tile.page` ve `Hit.page` sayfa uzayında, `target` ve `rect` görünen yerdir; `applyScroll` ikisini eşitler. Mevcut fare kodu görünen yerle çalışmaya devam eder.
- **Akıcılık.** Tekerlek hedefi değiştirir, 15 ms'lik zamanlayıcı yumuşatır. Bulanık duvar kağıdı bir kez çizilip saklanır, yoksa her karede yeniden hesaplanırdı.
- **Sürükleme.** Önizleme şeritte bir masaüstüne bırakılırsa pencere taşınır, hücrelerin arasına bırakılırsa sıra değişir. Etiket ve boş hücre yalnızca sıralar.

## Çizim ve açılış hızı

- **Ön pencere ekran kartında kalır.** Eskiden katmanlı pencereydi: her vurguda, harfte ve kaydırma karesinde tüm ekran belleğe çizilip `UpdateLayeredWindow` ile kopyalanıyordu. Artık `WS_EX_NOREDIRECTIONBITMAP` ve DirectComposition kullanır.
- **Arka pencere kopyalamalı sunumda kalır** (`DXGI_SWAP_EFFECT_DISCARD`): DWM önizlemeleri pencerenin kendi yüzeyinin üstüne biner, `ID2D1HwndRenderTarget` da böyle sunuyordu.
- **Açılış hazır görüntüyle başlar.** Duvar kağıdı 640 piksele küçültülüp saklanır, simgeler ve uygulama adları da durur. Duvar kağıdının dosyası değişirse yeniden okunur.
- **Bellek.** Ekran boyutundaki yüzeyler kapanınca, aygıt 10 dakika kullanılmayınca bırakılır.

Ölçüm (Ryzen 5 5500, RTX 4060, 3840×2400 duvar kağıdı, SSH oturumunda, sunum hariç; ortanca):

| | Eski | Yeni |
|---|---|---|
| Ön kare, 1920×1200 | 9,3 ms | 0,5 ms |
| Ön kare, 3840×2160 | 29,3 ms | 0,5 ms |
| Bulanık zemin, açılış başına | 40 ms | 0,4 ms |

## Dokunmatik yüzey ve uygulama pencereleri

- **Hareketi Berth tanır.** Eskiden Windows'un üç parmak hareketi "Özel kısayol"a atanıyordu; Windows hareketin bittiğini bekleyip tuş gönderdiği için yavaştı. Artık hassas dokunmatik yüzeyin ham dokunmaları Raw Input ile okunur (`touchpad.cpp`, digitizer 0x0D/0x05, `RIDEV_INPUTSINK`) ve `SwipeRecognizer` (`core/gesture.h`, testli, Mac'teki `MultiFingerSwipe`'ın karşılığı) yönü bulur. Windows'un kendi üç parmak hareketleri "Hiçbir şey" yapılmazsa ikisi birlikte çalışır; ayarlar kartı bunu söyler.
- **Rapor ayrıştırma.** Her parmak bir bağlantı koleksiyonunda; X/Y aralığı değer yeteneklerinden okunur. Karma kipte bir çerçeve birden çok rapora bölünür, ilk raporun parmak sayısı (0x54) çerçevenin sonunu belirler. Parmaklar kalkınca boş çerçeve gelmezse 250 ms sessizlik oturumu bitirir.
- **Uygulama pencereleri.** Yukarı sahne, aşağı öndeki uygulamanın pencereleri (`focusApp_`, `layoutAppWindows`, yerleşim `exposeFrames`). Uygulama, öndeki pencerenin süreciyle bulunur; öndeki pencere yoksa (oturum bağlı değil, kilitli) hiçbir şey açılmaz. Kısayol Ctrl+Alt+Shift+↓; Mac köprüsünden "APPWINDOWS" satırı aynı işi yapar.
- **Doğrulama.** Kısayol ve Mac köprüsü dokunmatik yüzeyi olmayan bir Windows 11 masaüstünde denendi. Dokunmatik yüzeyli bir cihazda henüz denenmedi.

## Windows 11 25H2 (26200) üzerinde ölçülenler

- DWM önizlemesi başka masaüstündeki ve küçültülmüş pencerelerde de görüntü veriyor, izin istemiyor.
- Başka sürecin penceresi başka masaüstüne taşınabiliyor; masaüstleri sıralanabiliyor ve oluşturulabiliyor.
- `SetForegroundWindow` masaüstü değiştirmiyor; önce masaüstüne geçmek gerekiyor.
- Görev çubuğu düğmeleri UI Automation ile uygulama kimliği ve konumuyla okunuyor.
- Görev çubuğu simgesinin üstünde Windows'un kendi önizlemesi de açılıyor ve 24H2'den beri yerleşik ayarla kapanmıyor (`ExtendedUIHoverTime` ve `TaskbarNoThumbnail` denendi, etkisiz). Bu önizleme ayrı bir pencere değil, görev çubuğunun içinde çiziliyor. Panel bu yüzden onun üstünde (yaklaşık 171 nokta yukarıda) açılır; aradaki koridor panelden sayılır. Görev çubuğu sola ya da sağa yaslıyken Windows kartları alt alta dizer ve önizleme yaklaşık 202 nokta yana taşar. Panel de onun yanında açılır, kartlar tek sütunda en çok 6 tane olur, ekranın yüksekliğine sığmayanlar gösterilmez.

## Mac'in klavyesini ve faresini kullanma

Ayarlar > Mac bağlantısı > "Mac'in klavyesini ve faresini kullan" (`shareInput`). Aynı adres ve kodla ikinci bir bağlantı (`InputShareLink`, src/app/share.cpp) açılır; protokol ve şifreleme Mac'teki docs/mac-notes.md "Klavye ve fare paylaşımı" bölümünde. Hareket mutlak `SendInput` (`MOUSEEVENTF_VIRTUALDESK`) ile basılır: Mac zaten ivmelendirdiği için göreli hareket Windows'ta bir kez daha ivmelenirdi. Tuşlar tarama koduyla gider, karakteri Windows'un dizilimi üretir. Shift basılıyken imleç bir kenara 30 piksel itilince Mac'e `exit` gider. Pano `AddClipboardFormatListener` ile izlenir. Yönetici olarak çalışan pencerelere ve kilit ekranına basılamaz (UIPI).

`settings.ini` dar karakterli `wofstream` ile yazılıyor: elle düzenlerken UTF-16 kaydetmek dosyayı okunmaz yapar.
