# Berth, macOS: mühendislik notları

Mac sürümünün nasıl çalıştığı ve hangi kararın neden alındığı (ölçümlerle). Kullanıcı belgesi için ana dizindeki README.

```bash
./Scripts/make-app.sh debug && open "/Applications/Berth.app"
```

```bash
swift test
```

Açmak için ⌥⇧Space ya da menü çubuğu simgesi. Kapatmak için Esc, boşluğa tıklama ya da aynı kısayol.
Ekran Kaydı (önizleme, başlık) ve Erişilebilirlik (pencereye geçiş) izni gerekir.

## Yapı

- `Sources/BerthCore`: yerleşim ve kurallar. AppKit yok, testli.
- `Sources/Berth/SkyLight.swift`: belgesiz API'nin tamamı, yalnızca okuma. Bozulursa masaüstü bilgisi kaybolur, uygulama çalışır.
- `SceneSnapshot`: sistemden o anki durumu okur.
- `SceneView`: Core Animation ile sahne, animasyon, fare ve klavye.
- `WindowActivator`: ölçülmüş pencereye geçiş yolları.

## Kurallar

- Hücrenin yeri yalnızca sıra ve hücre boyutundan gelir; pencere sayısı girdi değildir.
- Hücre boyutu ilk görüldüğünde pencere sayısından seçilir, sonra yalnızca kullanıcı değiştirir.
- Yığındaki pencere sırası açılış sırasıdır; kullanım sırayı değiştirmez.

## Sahnede kaydırma ve sıralama

Ayarlar > Genel > Sahne açıkken (varsayılan kapalı) sabit olmayan uygulamalar ilk görünümün altında kendi hücreleriyle listelenir. İlk görünüm ayar kapalıykenkiyle aynıdır, çipler de yerinde kalır.

- **Katmanlar.** `chrome` kaymaz (şerit, arama). `page` kırpan katmandır; `pageChrome` ve `tileHost` onun içinde görünüm uzayında kurulur, kaydırma yalnızca `page.bounds.origin` değiştirir. Bu yüzden hedefler de ikiye ayrıldı: `hits` görünüm uzayında, `pageHits` sayfa uzayında.
- **Üst kırpma yalnızca kaydırılmışken.** Sahne açılırken pencereler gerçek yerlerinden uçar; üst kenar baştan kırpılsa şeridin hizasında kesilirlerdi. Görünmeyen önizlemeler uçmaz, solarak gelir.
- **Yerleşim.** Bu bölüm `StageLayout.placeFlowing` ile kurulur: yukarıdan başlar, 12 hücrede bir uzar, böylece uygulama çoğaldıkça hücreler ekrana sığmak için küçülmez. Sabit olmayan uygulamanın yeri ada göre değişebilir; "yeri sabit" kuralı yalnızca sabitlenenler için geçerlidir.

Sabit hücre herhangi bir yerinden (önizleme, etiket, boş kısım) sürüklenir. Bırakılan yer belirler: hücrelerin arası sırayı değiştirir, önizleme için şerit eskisi gibi tam ekrana alır. Tam ekran pencere şeride bırakılamaz ama hücresiyle sıralanabilir. Arama ya da pencere paneli açıkken sıralama yoktur.

## Pencereyi tam ekranlar arasına yerleştirme

Önizleme üstteki şeride sürüklenip iki alanın arasına bırakılır. Pencere tam ekrana geçer, sonra yeni alan bırakılan yere taşınır. Tam ekran alanların sırası buradan değiştirilemez: bunu macOS yalnızca kendi Mission Control'ünde yapıyor, o yüzden tam ekran pencereler ve şeritteki küçük resimler sürüklenmez.

macOS sırayı değiştiren bir API sunmuyor, `yabai` de bunun için SIP'in kapatılmasını istiyor. Bu yüzden `MissionControlDriver` Mission Control'ü açıp şeridindeki sürüklemeyi taklit ediyor. Mission Control birkaç saniye görünür ve imleç bu sırada kullanılır.

Ölçülen kurallar:

- Küçük resimler kapalıyken ekranın üstündedir. Şerit açılmadan sürükleme başlamaz.
- Bir alanın üstüne ya da ilk alanın soluna bırakmak Split View oluşturabilir. Bu yüzden yalnızca aralara ve en sağa bırakılır; en sol iki sürüklemeyle elde edilir (`SpaceOrder.plan`).
- Alan tutulunca diğer küçük resimler kayar. Bırakma noktası önceden hesaplanmaz, iki komşunun o anki konumundan okunur; yoksa alanlar yan yana birleşir.
- Şerit başlıkları beklenen alanlarla tutmazsa hiçbir şey sürüklenmez. Başlık uygulama ya da pencere adı olabilir.
- Sonuç her seferinde macOS'tan geri okunur; olmadıysa pencere tam ekran kalır ve uyarı çıkar.

## Dock önizlemesi ve ayarlar

Dock simgesinin üstüne gelince uygulamanın tüm masaüstlerindeki pencereleri simgenin yanında açılır. Yoklama yok: Dock seçili simge değişince Erişilebilirlik bildirimi gönderiyor. Panelin kapanması Dock seçimine değil imlecin yerine bakar, çünkü imleç panele geçince seçim temizlenmeyebiliyor.

Yan Dock'ta (sol/sağ) panelin üstü simgenin üstüyle aynı hizadadır; simgeye ortalanınca panel simgenin çok üstüne taşıyordu. Kartlar 168×100 (önceden 200×124), başlık 30 nokta; uygulama adı düğmelere kadar uzanır, düğme açıklaması görünürken ad gizlenir (ayrı açıklama alanı adı "Clau…" diye kesiyordu).

Panelin başlığında Dock'ta tutulan uygulamalar için "Dock'tan çıkar" düğmesi var; kapalı ama Dock'ta duran uygulamada yalnızca bu düğmeyle küçük bir panel açılır. Tutulup tutulmadığı `com.apple.dock persistent-apps`'ten okunur. Çıkarma Dock'un kendi menüsüyle yapılır (`DockKeep`): simgede `AXShowMenu`, Seçenekler altında çalışan uygulamada işaretli "Dock'ta Tut", kapalı uygulamada "Dock'tan Çıkar" seçilir. Ayar dosyasını yazıp Dock'u yeniden başlatmaktan temiz: kullanıcının sağ tıkla yaptığının aynısı. Başlıklar Dock'un `DockMenus.strings` dosyalarından (`OPTIONS`, `KEEP_IN_DOCK`, `REMOVE_FROM_DOCK`) her dil için okunur. Çalışan uygulamanın simgesi, macOS'ta da olduğu gibi, uygulama kapanana kadar durur.

Menü çubuğu simgesi: sol tık sahneyi açar, sağ tık menüyü (Ayarlar, Çık). Ayarlarda kısayol, Dock önizlemesi, oturum açılışı, sabit uygulamalar ve izin durumu bulunur.

## Ekran Kaydı izni isteğe bağlıdır

Ayarlar > Genel > Pencere önizlemeleri. İzin ilk açılışta istenmez; kullanıcı önizlemeleri açarsa istenir.

- **Açıkken:** Görüntüler yalnızca sahne ya da Dock önizlemesi açılınca alınır. Arka planda yakalama yoktur.
- **Kapalıyken:** Hiç ekran yakalaması yapılmaz. Kartlar simge ve başlıkla çizilir. Başlıklar Erişilebilirlik'ten okunur; başka alandaki pencerelerde ve aynı kareyi paylaşan pencerelerde "Uygulama · Pencere N" görünür.
- **Duvar kağıdı:** Her iki durumda dosyasından okunur, yakalama yalnızca dosya okunamazsa denenir.

Debug derlemede izinsiz durumu sınamak için: `defaults write io.github.brkhsdmr.berth simulateNoScreenRecording -bool YES`

## Açılış yolları

Ayarlar > Açılış sekmesinde seçilir; hiçbiri sistem ayarını değiştirmez:

- **Klavye kısayolu:** açılıp kapatılabilir, tuşları değiştirilebilir.
- **Trackpad:** Kapalı, 3 parmak ya da 4 parmakla yukarı kaydırma.
- **Sıcak köşe:** dört köşeden biri ve bekleme süresi. macOS aynı köşeye bir eylem atamışsa ayarlarda uyarı çıkar.
- **Menü çubuğu simgesi:** her zaman açar ya da kapatır.

## Sahnede klavye

- Arama kutusuna tıklanır ya da doğrudan yazılır; ⌘V yapıştırır, ⌘⌫ siler, Esc önce aramayı temizler.
- Oklar seçimi en yakın önizlemeye taşır, ↩ seçilene geçer. ⌘1…⌘9 şeritteki o alana geçer.
- Windows App gibi uzak masaüstü uygulamaları öndeyken klavyeyi kendileri yakalar; sahne açıkken uygulama öne alınır, kapanınca eski uygulama geri gelir. Windows App tam ekrandayken sol üst sıcak köşeden açılınca (imleç köşede, harici fareyle) Windows App Berth öne geçer geçmez kendini yeniden öne alıyordu ve sahne kapanıyordu; klavye alındıktan sonraki 1 sn içinde aynı uygulama kendiliğinden öne gelirse Berth odağı geri alır (en çok 3 kez).
- Windows App tam ekrandayken Dock (Berth'ün kenar şeridi ve macOS'un Dock'u) varsayılan olarak açılmaz (Ayarlar > Genel > "Windows App tam ekrandayken Dock'u göster"). macOS tam ekranda Dock'u başka bir uygulama için kapatmaya izin vermiyor; `FullScreenEdgeGuard` etkin bir olay musluğunda fare olaylarının konumunu Dock kenarından 6 nokta içeride tutar ve kenara doğru hareketi sıfırlar. 2 nokta yetmedi (imleç 1200 yükseklikte 1198'de dururken Dock açıldı). `CGWarpMouseCursorPosition` gerekmedi ve kenarda imleci takıltıyordu; yalnızca olay konumunu değiştirmek yetiyor (27.2). Bedeli: Windows'ta aynı kenardaki otomatik gizlenen görev çubuğu açılmayabilir. Aynı musluk (`FullScreenEdgeGuard`) üst kenarı da korur ("Windows App tam ekrandayken menü çubuğunu göster", varsayılan kapalı): imleç üst kenardan 6 nokta aşağıda tutulur, menü çubuğu ve Windows App'in başlığı inmez. Sol ve sağ uçtaki 24 nokta serbest: sıcak köşe çalışsın. Musluk etkin olduğu için her fare hareketi geri dönmesini bekler: ilk sürüm ana iş parçacığında çalışıp her olayda ekranları okuyordu ve Windows App öndeyken imleç yavaşladı. Şimdi musluk kendi iş parçacığında; ekranlar ve tam ekran durumu uygulama, masaüstü ya da ekran değişince ana iş parçacığında hesaplanır (0,6 sn sonra bir kez daha), Windows App önde değilken musluk kapalıdır.

## Birden çok ekran

Sahne imlecin olduğu ekranda açılır, tüm ekranların pencerelerini gösterir. Başka ekrandaki pencerenin rozetinde ekranın adı yazar ("Dahili ekran · Masaüstü"). Önizleme köşesindeki ekran düğmesi pencereyi sıradaki ekrana, aynı göreli yer ve boyutla taşır.

## Çalışma düzenleri

Ayarlar > Düzenler ya da menü çubuğu simgesine sağ tık: bu alanlardaki görünen ve küçültülmüş pencerelerin yeri, boyutu ve durumu adla saklanır. Düzen yeniden adlandırılabilir ve kısayol atanabilir. Yüklerken kapalı uygulamalar açılır, pencereleri gelince yerlerine konur. Eşleştirme önce aynı pencere, sonra aynı uygulama ve başlık, sonra uygulamanın kalan pencereleri (`LayoutMatcher`). Başka alandaki ve tam ekran pencereler kaydedilmez; macOS pencereyi alana taşımaya izin vermiyor.

## Windows'a köprü (RDP)

Ayarlar > Açılış > Uzak masaüstü açılınca uygulama 47654 numaralı TCP kapısını dinler (yalnızca Tailscale ve yerel ağ adresleri). Windows'taki uygulamaya bu Mac'in adı ve eşleştirme kodu girilince Windows bağlanır. Windows App'te o oturum öndeyken yukarı kaydırma, Windows'taki sahneyi açar ya da kapatır. Bağlantıyı Windows açtığı için orada güvenlik duvarı kuralı gerekmez. Tuşla iletmek denendi: Windows App yapay değiştirici tuşları geçirmiyor.

Birden çok bilgisayar bağlanabilir. Hareket, öndeki oturumun başlığında bilgisayarın adı ya da ayarlarda ona yazılan oturum adı geçen bilgisayara gider. Ayarlardan bağlantısı kesilen bilgisayara "BLOCKED" denir, izin verilene kadar bağlanamaz.

Aşağı kaydırma normalde macOS'un App Exposé'sine bırakılır. Bağlı bir bilgisayarın oturumu öndeyken alınır ve "APPWINDOWS" olarak gider. Karar hareketten önce verilmeli (tap iş parçacığı beklerse macOS onu kapatır): Windows App öndeyken yarım saniyede bir yenilenen bir bayrak tutulur. Hareket anında oturum değişmişse `CoreDockSendNotification` ile App Exposé açılır.

## Bellek

Program kodu ~2 MB. Asıl yük görüntüler: bulanık zemin küçük görüntüden üretilir (katman büyütür), pencere görüntüleri sahne kapandıktan 30 sn sonra bırakılır. Ölçüm (release, iki ekran): boşta ~29 MB, sahne açıkken ~60 MB; önce 107 MB'tı. Dili değiştirmek bunu değiştirmez: Swift de C++ gibi makine koduna derlenir, fark birkaç MB.

## Uyumluluk denetimi

Açılışta belgesiz işlevlerin (SkyLight, MultitouchSupport) bu macOS'ta bulunup bulunmadığı okunur. Bozulan varsa bir kez bildirilir; durum Ayarlar > İzinler'de görünür.

## Dağıtım

`./Scripts/make-release.sh <sürüm>`: Developer ID imzası, DMG ve Apple onayı. Ayrıntılar ve mağaza değerlendirmesi: `docs/distribution.md`.

## Trackpad hareketi

Mission Control'e atanan yukarı kaydırma, Dock'a ulaşmadan `CGEventTap` ile yakalanır ve sahneyi açar. Sistem ayarı değişmez, SIP gerekmez. Seçenek kapanınca ya da uygulama çıkınca Mission Control geri gelir.

Parmak sayısı ham dokunmalardan okunur (`MultitouchSupport`, belgesiz, izin gerektirmez). Dock hareketi seçilenden farklı parmakla geldiyse macOS'a bırakılır; 3 parmak seçilince 4 parmak Mission Control'ü açmaya devam eder. Seçilen parmak sayısı macOS'ta Mission Control'e atanmamışsa Dock hareketi hiç gelmez, kaydırma ham dokunmalardan tanınır (`MultiFingerSwipe`). Dokunma okunamazsa her parmak sayısı eskisi gibi yakalanır.

Ölçülen olay alanları belgesizdir (eksen 2 dikey, faz 1/2/4, ilerleme işareti yön), bir macOS güncellemesi bozabilir. Alanlar değişirse hareket olduğu gibi Dock'a geçer, Mission Control açılır. Kurallar `SwipeGestureInterpreter` içinde ve testli.

## Harici fare: hız ve ivme ayrı

macOS'ta "İzleme hızı" tek kaydırıcıdır: hızı artırmak ivme eğrisini de dikleştirir. Ayarlar > Fare ve klavye'de açıkken ayarı açık olan her bağlı harici fareye kendi iki değeri yazılır (fareler ürün adıyla ayrı saklanır, `mouseProfiles`; ayarı olmayan fare macOS'un ayarıyla çalışır) (`hidutil property --matching '{"Product":…}' --set …`, izin gerekmez, kalıcı değil):

- Hız: `HIDPointerResolution` = 400 / hız DPI (16.16). Fare düşük DPI'lı gibi gösterilir, kısa hareket hızlanır.
- İvme: `HIDMouseAcceleration` (16.16), sistem kaydırıcısıyla aynı ölçek (0 düz, 3 sistemin en diki, 5'e kadar).

Fare ürün adıyla eşlenir: HP Z3700 üretici ve ürün kimliğini ters bildiriyor. macOS değerleri fare yeniden bağlanınca, uyanışta ve Sistem Ayarları'nda fare kaydırıcısı oynatılınca ezer; bu üç durumda yeniden yazılır (bağlanma ve uyanışta 1 ve 3 sn sonra). Kapatılınca ya da Berth kapanınca varsayılan çözünürlük ve `com.apple.mouse.scaling` geri yazılır. "Berth önerisi" (2×, 3) HP Z3700 ile Windows'ta EPP açık, hız 20/20 hissine göre seçildi. "macOS değerleri" (1×, izleme hızı) farenin macOS'taki hissinin karşılığıdır.

Bluetooth LE fareler (DriverKit sürücüsü, `AppleUserHIDEventService`; Logi M240 ile denendi, macOS 27.2) yazılan çözünürlüğü yok sayar: işaretçi ivme filtresi (IOHIDFamily `IOHIDPointerScrollFilter`) çözünürlüğü önbellekten değil sürücünün kendi özelliğinden okur. Aynı farede `HIDPointerAccelerationMultiplier` (yalnız eğriye giren hızı kaydırır) ve `HIDUserPointerAccelCurves` (+ `HIDPointerAccelerationAlgorithm` = 1) da 16×'te bile etkisiz kaldı. İşleyen tek yol `HIDUseLinearScalingMouseAcceleration` = 1: ivme eğrisi kapanır, hareket `HIDMouseAcceleration` kadar büyür. Bu farelerde hız bu düz çarpana yazılır; ivmeyi Berth hesaplar (`PointerAccelerator`): yalnızca dinleyen bir olay musluğu imleç hareketinin hızını ölçer (çarpana bölünerek ham sayıma çevrilir, 30 ms'de yumuşatılır), çarpan `hız × (1 + ivme/2 × min(ham hız/1500, 1,5))` olarak `IOHIDServiceClientSetProperty` ile anlık yazılır (%4'ten küçük değişiklik yazılmaz), hareket 80 ms durunca hıza döner. Çarpan yalnızca değişince yazıldığı için macOS değeri dışarıdan kendi değerine çekerse fare bir sonraki hız değişimine kadar yanlış hızda kalabiliyordu (kullanıcı ara ara yavaşlama bildirdi, kaynağı görülemedi). Fare durgunken saniyede bir değer okunur; sapma varsa yeniden yazılır, servis düştüyse yeniden aranır (`MouseTuner` günlük kategorisi, notice). Başka bir istemciden 2,5 yazınca 1 sn içinde 3'e döndüğü denendi. Pebble M350s ile hız 2, ivme 3 doğal bulundu (2026-11-20). Hangi aygıtın hareket ettiği olaydan bilinmiyor; trackpad aynı anda kullanılırsa tahmin karışabilir. kapatılınca `HIDUseLinearScalingMouseAcceleration` = 0 ile macOS'un eğrisi geri gelir.

**2026-12-23, ivmesiz hız:** kullanıcı Mac'te ivme farklılığı hissettiğini, Windows'ta hissetmediğini söyledi; ivme ayarı kaldırıldı, yalnızca 1–20 kademe hız kaldı (`MouseProfile.windowsStep`). Bütün farelere düz ölçek yazılır (`HIDUseLinearScalingMouseAcceleration` = 1, `HIDMouseAcceleration` = kademe/20); kademe 20 = ölçek 3 (önce 1 yazıldı; "iyi" denen his aslında macOS'un kendi eğrisiydi (izleme hızı 2,5), ivmesiz 1× yavaş bulundu). Eski hız/ivme değerleri saklı ama kullanılmıyor. `FlatScaleKeeper` saniyede bir değeri okur, macOS ezdiyse yeniden yazar. `PointerAccelerator` kaldırıldı.

Önce Windows'un eğrisi birebir taklit edildi, kullanıcı aşırı hızlı buldu ve vazgeçildi; ölçümler ileride işe yarayabilir:
- Windows 11, hız 20/20, "İşaretçi hassasiyetini artır" açık: `SendInput` ile N birimlik göreli paketin piksel karşılığı zamandan bağımsız (8 ms arayla ya da art arda aynı). 1 → 1,12; 5 → 8,2; 10 → 21,25; 20 → 65,2; 40 → 172,75; 96 → 474; 16 birimden sonra doğru, eğim 5,375 px/birim.
- Hız kademeleri eğrinin tamamını kademe/20 oranında ölçekliyor (kademe 10'da her nokta tam yarısı).
- Mac'te Bluetooth HP Z3700 saniyede yaklaşık 70 olay veriyor (Windows'un 125 Hz alıcısının yarısı kadar): her olay yaklaşık iki raporu birleştiriyor, paket başına eğri Mac'te bu yüzden fazla hızlandırıyordu. Yeniden denenecekse eğri 8 ms'lik zaman dilimine göre hesaplanmalı. İmleç, olay musluğunda `CGWarpMouseCursorPosition` ile taşındı; trackpad, MultitouchSupport ile parmak değerken ayrıldı.

## Fare tekerleği

macOS tekerleğe ivme uygular: yavaş çevrilen tek çentik çok az kaydırır. Ayarlar > Fare ve klavye > Fare tekerleği açıkken `ScrollWheelTuner` satırlı (`kCGScrollWheelEventIsContinuous` = 0) tekerlek olaylarını yutar; her çentik yön korunarak "satır × 40 piksel" hedefe eklenir (Windows'ta 3 satır Chrome'da yaklaşık 100 piksel; 33 Mac'te yavaş bulundu) ve hedef 120 Hz'de kalanın %35'i kadar adımlarla, piksel cinsinden sürekli olaylar olarak gönderilir (`SmoothScroll`, yaklaşık 100 ms; %25 ağır geldi). Satırlı olayı yalnızca büyütmek (ilk deneme) Chrome'da çentikte sıçrama gibi, takılır gibi görünüyordu. Aynı yönde art arda gelen çentiklerde aralık 100 ms'den kısaysa mesafe `0,1 / aralık` katına (en çok 4) büyür: tek tek çevirmede Windows gibi sabit, hızlı çevirmede tekrar tekrar çevirmeden uzağa gidilir (sabit mesafe Mac'te yetersiz bulundu). Ters yöne dönülünce kalan bırakılır. Musluk ve adımlar kendi iş parçacığında: ana iş parçacığı meşgulken tekerlek takılmasın. Trackpad, Magic Mouse ve Berth'ün kendi olayları sürekli olduğu için değişmez. Windows App öndeyken dokunulmaz: Windows'ta tekerlek zaten Windows'un ayarıyla çalışıyor. macOS'un ayarına yazmadığı için Bluetooth LE fare sınırına takılmaz.

## Kenar geçişi

Ayarlar > Fare ve klavye > Kenar geçişi (varsayılan kapalı): imleç bir dış sol/sağ kenara, dikeyde seçilen ortadaki banda değince bir masaüstü geçilir. İmleç kenara dayanınca konumu değişmiyor, fare hareketi olayına güvenilmiyor; açıkken saniyede 30 kez yoklanır. Fare düğmesi basılıyken ve sahne açıkken tetiklenmez; tetikledikten sonra imleç kenardan 6 nokta ayrılmadan yeniden tetiklenmez. İsteğe bağlı basılı tutulacak niteleme tuşları (`edgeSwitchHoldKeys`; ⌃ ⌥ ⇧ ⌘ fn, birlikte de): seçildiyse yalnızca basılıyken geçer, tuşa kenarda beklerken basmak da geçirir (durum `NSEvent.modifierFlags`'ten okunur, izin gerekmez).

Geçiş Dock'a yapay dört parmak yatay kaydırma olayı göndererek yapılır (yöntem InstantSpaceSwitcher'dan, MIT): yapay ^←/^→ Dock'ta masaüstü değiştirmiyor, uzak masaüstü öndeyken klavye de oraya gidiyor. İlerleme 0,15 sn'de 8 adımda artar, macOS'un kayma animasyonu görünür. macOS 27'de Dock yapay olayı yok sayıyor; olay verisine ham IOHID yükü (alan 4205: kuyruk başlığı, akışkan dokunma hareketi, hız) eklenip ardından boş bir hareket olayı (tip 29) gönderilince kabul ediyor, yön de doğal kaydırma ayarına bağlı (ölçüldü, 27.2; iki yön de geçti). Hız eski yoldaki gibi 1: InstantSpaceSwitcher bitişte 9999 gönderiyor, kayma fırlatılmış gibi hızlı geliyor. Sahnede üst şeritteki masaüstüne tıklama ve pencereye giderken masaüstü değiştirme de aynı yolu kullanır (`SpaceSwitcher`); önceden eski olayla gidiyordu ve macOS 27'de tam ekran masaüstlerine geçmiyordu. Debug derlemede `edgeSwitchTest` bildirimi ("left"/"right") geçişi doğrudan dener.

## Trackpad hareket tablosu

Ayarlar > Trackpad: 3 ve 4 parmakla yukarı/aşağı kaydırmanın işi (Berth sahnesi, Mission Control, App Exposé, hiçbir şey); `trackpadGestures`, eski tek seçenekli `trackpadFingers` açılışta taşınır (sahne o parmak sayısında yukarı, kalan hücreler macOS'un o an yaptığı). Kurallar `TrackpadGestureMap` / `GestureRouting` içinde ve testli.

macOS dikey kaydırmayı parmak sayısı başına açıp kapatır (`TrackpadThree/FourFingerVertSwipeGesture` iki trackpad alanında ve `com.apple.trackpad.*VertSwipeGesture` bu bilgisayara özel genel alanda), açıksa yukarı Mission Control, aşağı App Exposé; ikisi Dock'ta ayrı açılır (`showMissionControlGestureEnabled`, `showAppExposeGestureEnabled`). Sistem Ayarları her biri için tek parmak sayısı gösteriyor: 3 ve 4 birlikte açıkken ekranda eksik görünür ama çalışır.

Hücrenin işi macOS'un o harekette zaten yapacağıysa Dock olayı macOS'a bırakılır (parmağı izleyen animasyon), değilse yutulup iş Berth'te yapılır (Mission Control `com.apple.expose.awake`, App Exposé `com.apple.expose.front.awake`). macOS o parmak sayısını kapatmışsa ham dokunmalardan tanınır. Bir hücre değişince macOS'un ayarı tabloya en yakın hâle yazılır (`systemEquivalent`): Berth kapalıyken de benzer davranılsın, Sistem Ayarları çelişmesin. macOS'un bu yazımı hemen mi yoksa oturum yeniden açılınca mı uyguladığı ölçülmedi; Berth açıkken tablo her iki durumda geçerli. Sistem Ayarları kapanınca macOS'un ayarı yeniden okunur.

## Niteleme tuşları

Ayarlar > Fare ve klavye > Klavye: dahili klavye için Windows'a yakın dizilim (Kontrol → Dünya, Komut → Kontrol, Dünya → Komut; Sistem Ayarları'nın bu seçimde yazdığı çiftler), her harici klavye için Windows klavyesi dizilimi (Ctrl → ⌘, Windows → ⌥, Alt → ⌃). macOS'un kendi ayarına yazılır (`com.apple.keyboard.modifiermapping.<üretici>-<ürün>-0`, bu bilgisayara özel genel alan; dahili klavye 0-0) ve hemen etkili olsun diye klavye servisine `hidutil` ile uygulanır: dahili klavyede `HIDKeyboardModifierMappingPairs`, harici klavyede `UserKeyMapping`. Bluetooth LE klavyeler (DriverKit, Designer Compact Keyboard ile denendi, 27.2) `hidutil` ile yazılan çifti yok sayıyor; macOS kendi ayarını onlara yalnızca bağlanma anında uyguluyor (olay servisinin `HIDEventServiceProperties` sözlüğündeki `HIDKeyboardModifierMappingPairs`). Ayar yazıldığında klavye bağlıysa eşleme bir sonraki bağlanmaya kadar gelmez. İlk sürüm `UserKeyMapping`'i her zaman tam yazıyordu; yeniden bağlanınca macOS'unki de devreye girip eşleme iki kez uygulandı (Ctrl → ⌘ → ⌥, Windows → ⌥ → ⌃, Alt → ⌃ → ⌘; olay dinleyicisiyle ölçüldü). Şimdi Berth macOS'un o an uyguladığı çiftleri okuyup yalnızca farkı `UserKeyMapping` olarak yazar: macOS uyguladıysa boş, uygulamadıysa eşlemenin kendisi, Windows App öndeyken macOS'unkinin tersi. Açılışta, klavye bağlanınca ve uyanışta (1 ve 3 sn sonra) yeniden hesaplanır.

Medya tuşları (Ayarlar > Fare ve klavye > Klavye, tanınan harici klavyelerde): Apple dışı klavyeler fn'siz F tuşu, fn ile tüketici sayfasından medya kullanımı gönderir; macOS'un "F1, F2 … standart işlev tuşu" ayarı (`com.apple.keyboard.fnState`) onlara etki etmez. Berth ikisini `UserKeyMapping` ile yer değiştirir (F tuşu ↔ `0xC_0000_00xx`), niteleme farkıyla aynı listeye eklenir (`MediaKeys`). Tablo klavyenin fn katmanından IOHIDManager ile ölçülür: Designer Compact Keyboard'da fn+F1 kod göndermiyor, F2 sessiz (E2), F3 ses azalt (EA), F4 ses aç (E9), F5 oynat/duraklat (CD), F6 medya seçimi (183), sonrası gezinme tuşları; yalnızca F2–F5 çevrilir. İlk tablo fn+F1'in boş olduğu fark edilmeden bir tuş kaymıştı. Windows App öndeyken saptanmış olarak kalkar ("Windows App öndeyken de medya tuşları fn'siz" kapalı): uzak masaüstünde F5 gibi tuşlar fn'siz F tuşu olarak gider. Ayar Berth'ün kendi tercihinde (`mediaKeyKeyboards`, `mediaKeysInWindowsApp`).

Windows bağlantısı > "Windows App öndeyken … eşlemesini kaldır": Windows App öne gelince eşlemesi olan harici klavyelerin servisine boş eşleme yazılır, arkaya geçince macOS'un ayarındaki eşleme geri yazılır. Niteleme tuşu basılıyken değiştirilmez. Dahili klavyeye dokunulmaz.

## Kapak kapalı, pilde uyumama

macOS kapak kapalı çalışmaya yalnızca adaptör takılıyken izin veriyor; pildeyken kapak kapanınca Mac uyuyor, harici monitör kararıyor. Herkese açık bir API yok. `pmset -a disablesleep 1` (MacBook Air M2, 27.2) uykuyu tümden kapatıyor: kapak kapanınca dahili ekran söner, monitör çalışır; boşta uyku da olmaz, Apple menüsündeki Uyu da çalışmaz. Ekranlar yine kararır.

- Root gerektiği için `BerthSleepHelper` (`SMAppService.daemon`, `Contents/Library/LaunchDaemons`) yapar. Kullanıcı bir kez Giriş Öğeleri'nde izin verir; sonra BTM'de `enabled, allowed` görünür (`sfltool dumpbtm`).
- NSXPC mach servisi `io.github.brkhsdmr.berth.sleephelper`; yalnızca aynı Team ID ile imzalı `io.github.brkhsdmr.berth` bağlanabilir. Tutan bağlantı koparsa (Berth kapanır ya da çöker) yardımcı uykuyu geri açar, 30 sn sonra çıkar.
- Berth uykuyu monitör bağlıyken (ya da "monitör yokken de" ayarı açıksa) ve adaptörde ya da pil %10'un üstündeyken kapalı tutar. Adaptörde de tutulur: kapak kapalıyken adaptör çekilince macOS hemen uyutuyor.
- Kapak kapalıyken `disablesleep` 0'a dönünce Mac hemen uyumadı (yalnızca kapanma anında karar veriliyor gibi); buna güvenilmez.
- Olaylar `~/Library/Logs/Berth/sleep.log`'a yazılır (release'te de): kapak (IOPMrootDomain `kIOPMMessageClamshellStateChange`, `AppleClamshellState`), uyku/uyanma, ekranlar, tutma değişiklikleri. "UYKUYA GİRİYOR … Berth tutuyor: evet" satırı yöntemin işe yaramadığı anı gösterir.
- Uyku kapalıyken Apple menüsündeki Uyu reddediliyor ve Berth'e bir bildirim gelmiyor. Bu yüzden Berth menüsünde (ve ayarlarda) "Şimdi uyut" var: yardımcı bağlantının tutuşunu bırakır, `IOPMSleepSystem` çağırır (olmazsa `pmset sleepnow`). Berth 90 sn ya da uyanana kadar uykuyu yeniden kapatmaz.
- "Monitör yokken de" açıkken isteğe bağlı süre (5–120 dk, varsayılan hiç): kapak monitörsüz o kadar kapalı kalırsa Mac uyutulur. Çantada iş sürsün isteyen "Hiç uyuma"da bırakır.

## Menü çubuğu: hızlı işlemler

Sağ tık menüsü kaldırıldı; simgenin üzerine gelince (0,18 sn bekleme) altında odak almayan bir panel açılır (`QuickActions.swift`, `.nonactivatingPanel`, `.popUpMenu` düzeyi). Sağ tık da aynı paneli açar, sol tık sahneyi. Panelin kapanması için imleç simgeden ve panelden 0,35 sn uzak kalmalı; ikisinin arasındaki boşluk birleşik alan sayılır. Odak almayan pencerede ilk tık düğmeye gitsin diye `acceptsFirstMouse`. Uyku anahtarları paneli kapatmaz, yerinde yenilenir; düzen silme iki tık ister.

## Yan yana pencerelerin yer değiştirmesi

Odaktaki pencere (AX `kAXFocusedWindow`) ile aynı ekranın öbür yarısındaki pencere (ekrandaki pencereler önden arkaya `CGWindowList`, eş seçimi `SideSwap`) kareleriyle takas edilir; çizgi kaydırılmışsa oran korunur, sola gelen öne alınır. Tetikleyiciler: genel kısayol (varsayılan ⌃⌥Space), hızlı işlemler paneli, isteğe bağlı tek tuş.

- Microsoft Designer Compact'in emoji tuşu kendine özgü bir kod göndermiyor: sol Ctrl+Shift+Alt+Win+Space (HID'de E0–E3 ve 0x2C, ölçüldü). macOS eşlemesinden sonra ⌃⌥⇧⌘Space; kısayol olarak kaydedilebilir.
- Tek tuş (`SoloModifierDetector`): sağ değiştirici tek başına ve 0,5 sn'den kısa basılıp bırakılınca. Aygıta bağlı bayrak bitleriyle sağ/sol ayrılır; arada tuş, tık ya da başka değiştirici varsa sayılmaz (sağ Option ile özel karakter yazmak tetiklemez). Yalnızca dinleyen olay musluğu.
- Windows App (ve öbür uzak masaüstü uygulamaları) öndeyken kısayol bırakılır, tek tuş yok sayılır: emoji tuşu Windows'ta çalışmaya devam etsin.
- Bluetooth LE fare boşta bağlantıyı bırakıp yeniden bağlanınca yeni olay servisi, run loop'a bağlanmamış eski `IOHIDEventSystemClient`'ın listesinde görünmüyordu: çarpan yazılamıyor, fare yalnızca hidutil'in düz hızında (ivmesiz) kalıyordu, öz denetim saatlerce saniyede bir "servis bulunamadı" yazdı. İstemci artık her aramada yeniden kuruluyor. Kullanıcı yavaşlığı telafi için hızı 4'e çıkarmıştı; düzeltmeden sonra önerilen 2,0 / 3,0 (Windows'ta 20/20 + hassasiyet açık) yine Windows gibi geldi.
- Bölge (`WindowRegion`): ekranın bir yarısında üst üste duran pencereler (kesişim küçüğün alanının en az %70'i, alan oranı en az 0,6). Yer değiştirmede bölgeler birlikte taşınır (ayar: yalnız üstteki). Pencereler belgesiz `_AXUIElementGetWindow` ile CGWindowID'den bulunur; aynı karede üst üste duran iki Chrome penceresi başka türlü ayırt edilemiyor.
- Taşımak katman sırasını değiştirmiyor. Her pencereyi `kAXRaise` + etkinleştirme ile sırayla öne almak sırayı karıştırdı (etkinleştirme zaman uyumsuz, öndeki Chrome arkaya düştü); yalnız sola gelen bölgenin en üstteki penceresi odağa alınır.
- Katman geçişi: bölgedeki en alttaki pencere öne alınır, tekrarlandıkça hepsi sırayla gelir (ikinciyi almak iki pencere arasında takılırdı). Tek tuş ayarı; Designer'da AltGr kullanıcının eşlemesinde sağ ⌃ (keyCode 62).
- Fareyle bölge denetimi için dört yer denendi, hepsi ayarda kalıyor (yalnız tutamaç varsayılan açık değil; hepsi kapalı başlar):
  - Bölme tutamacı (`SplitHandles`): `SplitLayout.detect` ile bulunan çizginin üstünde ince çizgi, üzerine gelince ◀ ⇄ ▶; sürükleyince iki bölge birlikte boyutlanır, çift tık eşitler. Ortada 76 pt'lik hedefi tutturmak zor geldi; varsayılan konum üst.
  - Menü çubuğu ⇄ öğesi (`RegionMenu`): üzerinde 0,4 sn durunca yer değiştirir, tıklayınca pencere listesi ve oranlar kartı. Menü çubuğunun Berth'ten ayrı bir yerde olması istendi, sonra palete geçildi.
  - Yuvarlak simge (`RegionPalette`): tıkla yer değiştir, üzerine gel yarım daire menü (Sol katman, Yer değiştir, Eşitle, Sağ katman; ekranın içine doğru, hepsi simgeden eşit uzaklıkta), düğmenin üzerine gelince etkilenecek bölge ekranda turuncu çerçeveyle gösterilir. Tek sıra küçük düğmelerde ve "üzerinde durunca çalış"ta seçim zordu; yay + tıklama daha iyi oldu.
  - Dock kipi: aynı yay Berth'in Dock simgesinin üstünde (`DockWatcher` zaten izliyor), tıklama `applicationShouldHandleReopen` ile yer değiştirir ve odağı önceki uygulamaya verir. Çalıştı ama kullanıcı beğenmedi; yuvarlak simgeyle birlikte kapatıldı.

## Klavye ve fare paylaşımı (Windows'larla)

Ayarlar > Windows bağlantısı > Klavye ve fare paylaşımı. Windows'taki Berth, köprünün kapısına (47654) ikinci bir bağlantı açar ve ilk satırı `SHARE1 <açık anahtar>` olur; köprü bu bağlantıyı `InputShare`'e devreder.

- Şifreleme (`ShareLink`): X25519 ile ortak sır, HKDF-SHA256 (tuz: eşleştirme kodu, bilgi: "berth-share-1" + iki açık anahtar) ile iki yönlü AES-256-GCM; çerçeve 4 bayt uzunluk + şifreli metin + etiket, nonce yön başına sayaç. Kod ağdan geçmez; Windows'un ilk şifreli iletisi çözülemezse kod yanlıştır. Windows'ta X25519 bağımsız C++ (TweetNaCl'den, RFC 7748 vektörüyle testli), HKDF ve GCM BCrypt; `Berth.exe --share-selftest` CryptoKit'in ürettiği değerlerle karşılaştırır.
- İlk sürümde Mac'teki `ShareLink` nesnesini kimse tutmuyordu: el sıkışma yanıtı gidiyor, Windows'un şifreli selamı okunmadan kalıyordu (bağlantı CLOSE_WAIT'te 42 bayt okunmamış). Bağlantı açık kaldıkça kendini tutuyor.
- Düzen: Windows'lar monitörde yan yana (sol/sağ, bağlanan ilk bilgisayar sola), Mac kendi ekranında. ⌃⌥1/2/3 Mac / sol / sağ; eşlemeli Windows klavyesinde Ctrl+Alt ⌘⌃ geldiği için o da kayıtlı. Windows'tayken kısayol yakalama musluğunda tanınır.
- Shift + kenar: Mac'te sol/sağ kenar o yandaki bilgisayara; Windows'ta (Shift durumunu Windows kendi bastığı tuşlardan bilir) alt kenar ve dış kenar Mac'e, iç kenar öbür bilgisayara (`ShareRoute`). İmleç hep hareket yönünün karşı kenarından, aynı yükseklikte girer: sürüklemeye aynı yönde devam edilir. Windows `exit` bildirir ama denetimi Mac `leave` gönderene kadar bırakmaz; bağlanmamış kenar hiçbir şey yapmaz.
- Windows'tayken Mac'teki imleç `CGAssociateMouseAndMouseCursorPosition(0)` ile ayrılsa da kıpırdıyordu (kullanıcı fark etti); her harekette sabit noktaya geri alınır (bastırma aralığı 0) ve `SetsCursorInBackground` bağlantı özelliğiyle gizlenir.
- Tuşlar macOS sanal kodundan Windows tarama koduna (`ShareKeyMap`); ISO klavyede Apple'ın değiştirdiği iki tuş düzeltilir. Harici klavyenin niteleme eşlemesi Windows'tayken kalkar (`RemoteKeyboardMapping.forced`), dahili klavyede "Windows'a yakın" eşlemeyle boşluğun yanındaki tuş Ctrl olur. Kaydırma: 40 piksel = bir satır, kesirler birikir.
- Pano düz metin, 1 MB'a kadar, bağlı tüm bilgisayarlarla; yankı son alınan metinle önlenir. İki yönde, Türkçe karakterlerle denendi.
- Monitörün sağ yarısının girişini DDC/CI ile değiştirme denendi (LG, model kodu WK95U): Mac'ten USB-C → HDMI dönüştürücü DDC geçirmiyor (`0xE0114000`); DisplayPort ile bağlı Windows.tan okuma ve yazma çalışıyor ama `0x60`, `F5`, `F6` PBP'de görünür bir şey değiştirmedi. LG'de giriş `F4` ve 0x50 kaynak adresiyle değişiyor (Windows'ta yalnızca NVAPI/IGCL ile yazılabilir); ikinci pencerenin girişi için belgelenmiş kod bulunamadı. Kullanıcı düzeni değiştirdi (monitörde iki Windows, Mac kendi ekranında), giriş değiştirmeye gerek kalmadı.
- Performans (kullanıcı geçişte hafif takılma fark etti): köprü dinleyicisinde Nagle kapalı (`noDelay`; küçük çerçeveler onay beklerken 40–200 ms gecikebiliyordu, Windows tarafında zaten kapalıydı); Windows'ta AES-GCM sağlayıcısı süreçte bir, anahtar bağlantıda bir kez kurulur (her iletide açılıyordu); yakalama musluğu kendi iş parçacığında (`CaptureRelay`); gönderilmeyi bekleyen çerçeve üçü aşınca hareketler tek harekette toplanır, tık ve tuş önceki hareketin önüne geçmez. Sonrasında "mükemmel" bulundu.
- Pano dosyalara dokunmaz: Finder'da kopyalanan dosyanın adı panoda düz metin olarak da durur; onu göndermek, RDP ile bağlanılan Windows'ta Windows App'in koyduğu dosya kaydını silip yapıştırmayı bozuyordu. Mac'te dosya URL'si, Windows'ta `CF_HDROP` / `FileGroupDescriptorW` varsa eşitleme atlanır; Windows'ta pano aynı metni taşıyorsa üzerine yazılmaz.

## Berth Dock'u ve ekran ayrımı

Ayarlar > Genel > Berth Dock'u (`ScreenDocks`, `BerthDock.swift`). macOS'un Dock'u tek ekranda durur, başka ekrana komşu kenara yerleşemez (harici ekran üstte, dahili altta iken harici ekranın altına alınamıyor) ve ekrana göre süzülemez. Açıkken her ekran, seçilen kenarda kendi Dock panelini alır (Dock düzeyinde, tam ekran alanlarına girmez; orada kenardan açılan şerit aynı listeyle çalışır).

- Liste macOS Dock'undan okunur (Erişilebilirlik; Dock gizliyken de okunuyor): sabitlenenler (`persistent-apps`, Finder dahil) yalnızca ana ekranda hep durur (önce her ekranda duruyordu, kullanıcı istemedi), öbür ekranlarda yalnızca o ekranda penceresi olanlar; nokta o ekranda pencere var demek. Pencere dizilimi ucuz bir imzayla (ekrandaki pencerelerin sahibi ve ekranı) 1,5 sn'de bir denetlenir, değiştiyse liste yeniden kurulur.
- Üzerine gelince o ekrandaki pencerelerin önizlemesi açılır (kullanıcı önce tıklamayla istedi, deneyince geri aldı). Tıklamak o ekrandaki en öndeki pencereyi öne alır. O ekranda pencere yoksa orada yeni pencere açılır: çalışan uygulamada menü çubuğundaki ⌘N öğesine basılır, yeni pencere (tıklamadan önceki pencere kimlikleri dışında kalan) başka ekranda belirirse bu ekrana taşınır; kapalı uygulama açılıp ilk penceresi taşınır.
- macOS Dock'unun gizlenmesi (`SystemDockHider`): otomatik gizleme açılır ve `autohide-delay` 100000 yapılır (Dock bir kez yeniden başlar), imleç kenarda beklese de çıkmaz. Berth kapanırken otomatik gizleme eski durumuna döner (Dock görünür), gecikme yerinde kalır; özellik kapatılınca gecikme silinir ve Dock yeniden başlatılır. Bu sırada "önizleme açıkken Dock gizlenmesin" devre dışıdır.
- Panel macOS'a yer ayırtamaz (büyütülen pencere altına giriyordu). Yerine `trim`: yarım saniyede bir ekrandaki pencerelere bakılır, Dock'un kenarına tam oturan (3 nokta içinde: büyütme, yaslama) pencere Dock'un üstünde bitecek şekilde kısaltılır; elle yerleştirilene, fare düğmesi basılıyken ve tam ekran alanında dokunulmaz, küçülmeyi reddeden pencerede ısrar edilmez. Berth'in kendi yerleşimleri (`cgVisibleFrame`) aynı payı (`ScreenDocks.reserved`) düşer.
- Tıklanan ekranın penceresi tek başına öne gelir (`WindowActivator.focusOnly`): `NSRunningApplication.activate()` ve `AXFrontmost` uygulamanın bütün pencerelerini, öbür ekrandakini de öne getiriyordu. AltTab ve yabai'nin yolu: `GetProcessForPID`, `_SLPSSetFrontProcessWithOptions(psn, pencere, 0x200)`, iki `SLPSPostEventRecordTo` kaydı ve `AXRaise`; hepsi `dlsym` ile aranır, yoksa olağan yola düşülür. Küçültülmüş pencere önce `AXMinimized = false` ile geri açılır, 0,35 sn sonra aynı yolla öne alınır. Başka masaüstündeki pencerede olağan yol (bütün pencereler) sürüyor.
- Bir pencere küçültülünce ya da kapanınca macOS odağı aynı uygulamanın kalan penceresine verir ve onu başka ekranda da olsa öne getirir (dahili ekrandaki Chrome küçültülünce harici ekrandaki Chrome öne geliyordu). `keepOtherDisplaysOrder` çeyrek saniyede bir ekrandaki sırayı karşılaştırır: kaybolan pencerenin uygulaması başka ekranda öne geçtiyse o ekranın eski öndeki penceresi `focusOnly` ile geri alınır, sonra odak pencerenin kaybolduğu ekranda kalan en öndeki pencereye verilir.
- Sahnede de aynı kural: ana ekran dışındaki ekranda, orada penceresi olmayan sabit uygulamaların hücresi gösterilmez (`sceneArrangement`; kayıtlı düzen değişmez). Çalışma düzenleri ekran ayrımından etkilenmez (`allDisplays`).
- Ekran ayrımı (`SceneSource.currentDisplayOnly`, varsayılan açık): birden çok ekranda sahne, arama ve önizleme yalnızca verilen ekrandaki pencereleri alır (pencerenin ortasının düştüğü ekran; o ekranın bütün masaüstleri ve tam ekranları).
