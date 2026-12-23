import AppKit
import BerthCore

/// Berth'in ekran Dock'ları: her ekranda, seçilen kenarda duran kendi Dock'u.
///
/// macOS'un Dock'u aynı anda tek ekranda durur, başka ekrana komşu kenara yerleşemez (ör. alttaki
/// dahili ekranın üstündeki harici ekranın alt kenarı) ve ekrana göre süzülemez. Burada her ekran
/// kendi Dock'unu alır: Dock'a sabitlenen uygulamalar macOS'un Dock'undaki sırayla ana ekranda durur,
/// öbür ekranlarda yalnızca o ekranda penceresi olan uygulamalar görünür; çalışma noktası o ekranda
/// pencere olduğunu gösterir. Simgenin üstüne gelince o ekrandaki pencerelerin önizlemesi açılır;
/// tıklamak o ekrandaki pencereyi öne alır, pencere yoksa o ekranda yeni pencere açar.
///
/// Masaüstlerinde hep görünür; tam ekran alanlarına girmez (orada kenara gelince açılan şerit
/// çalışır, `FullScreenDockController`). macOS'a yer ayırtamaz; onun yerine Dock'un kenarına kadar
/// uzanan (büyütülmüş, yaslanmış) pencereler Dock'un üstünde bitecek şekilde kısaltılır (`trim`).
/// Liste olaylarla ve ekrandaki pencere dizilimi değişince yenilenir.
@MainActor
final class ScreenDocks {
    struct ScreenConfig: Equatable {
        var shown = true
        var edge = DockEdge.bottom
    }

    /// macOS Dock'unun listesi (sırasıyla; Dock gizliyken de okunur).
    var systemEntries: (() -> [DockWatcher.Entry])?
    /// O ekranda penceresi olan uygulamaların kimlikleri.
    var appsWithWindows: ((NSScreen) -> Set<String>)?
    var onChoose: ((DockWatcher.Entry, CGRect, NSScreen) -> Void)?
    var onHover: ((DockWatcher.Item?) -> Void)?

    /// Dock'un ekranda kapladığı kalınlık (kenardan, boşluklarıyla): Berth'in kendi yerleşimleri de
    /// (yan yana, yeni pencere) bu alanı boş bırakır.
    nonisolated(unsafe) static var reserved: [CGDirectDisplayID: (edge: DockEdge, thickness: CGFloat)] = [:]
    /// Pencereyi verilen kareye yerleştirir (CG koordinatları).
    var onTrim: ((pid_t, CGWindowID, CGRect) -> Void)?
    private var trimmed: [CGWindowID: CGRect] = [:]
    /// Yalnızca verilen pencereyi öne alır (`WindowActivator.focusOnly`).
    var onFocus: ((pid_t, CGWindowID) -> Void)?
    private struct Ordered: Equatable {
        let id: CGWindowID
        let pid: pid_t
        let display: CGDirectDisplayID
    }
    /// Ekrandaki pencereler, önden arkaya (son bakışta).
    private var lastOrder: [Ordered] = []

    private var enabled = false
    private var configs: [String: ScreenConfig] = [:]
    private var bars: [CGDirectDisplayID: Bar] = [:]
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var signature = ""
    private var pending: DispatchWorkItem?

    /// Ekranın kalıcı kimliği (ayarlar bununla saklanır).
    static func key(for screen: NSScreen) -> String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(screen.displayID)?.takeRetainedValue() else { return "\(screen.displayID)" }
        return CFUUIDCreateString(nil, uuid) as String
    }

    func configure(enabled: Bool, configs: [String: ScreenConfig]) {
        self.enabled = enabled
        self.configs = configs
        if enabled { start() } else { stop() }
        refresh(force: true)
    }

    func config(for screen: NSScreen) -> ScreenConfig { configs[Self.key(for: screen)] ?? ScreenConfig() }

    /// O ekranda Dock'un durduğu kenar; Dock kapalıysa ya da o ekranda gösterilmiyorsa nil.
    func edge(for screen: NSScreen) -> DockEdge? {
        guard enabled else { return nil }
        let config = config(for: screen)
        return config.shown ? config.edge : nil
    }

    /// Görünen Dock'ların kareleri (NSScreen uzayı).
    var frames: [CGRect] { bars.values.filter { $0.panel.isVisible }.map(\.panel.frame) }

    /// O ekranın Dock listesi: o ekranda penceresi olanlar; ana ekranda sabitler de (penceresi olmasa da).
    /// Öbür ekranlarda penceresiz sabitler listelenmez; hiç pencere yoksa o ekranda Dock görünmez.
    func entries(for screen: NSScreen) -> [DockWatcher.Entry] {
        let present = appsWithWindows?(screen) ?? []
        let isMain = screen.displayID == CGMainDisplayID()
        var result: [DockWatcher.Entry] = []
        var separator = false
        for var entry in systemEntries?() ?? [] {
            separator = separator || entry.separatorBefore
            let hasWindows = entry.bundleID.map(present.contains) ?? false
            // Finder sabitler listesinde yoktur ama Dock'ta hep durur.
            let kept = isMain && (entry.bundleID.map { $0 == "com.apple.finder" || DockKeep.isKept(bundleID: $0) } ?? false)
            guard kept || hasWindows else { continue }
            entry.isRunning = hasWindows
            entry.separatorBefore = separator && !result.isEmpty
            separator = false
            result.append(entry)
        }
        return result
    }

    func refreshSoon() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refresh(force: true) } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func start() {
        guard timer == nil else { return }
        // Pencere bir ekrandan öbürüne taşınınca ya da açılıp kapanınca: ucuz bir imza değişirse yenilenir.
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh(force: false)
                self?.trim()
                self?.keepOtherDisplaysOrder()
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSoon() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSoon() }
        })
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        bars.values.forEach { $0.panel.orderOut(nil) }
        bars = [:]
        Self.reserved = [:]
        trimmed = [:]
    }

    /// Bir pencere küçültülünce ya da kapanınca macOS odağı aynı uygulamanın kalan penceresine verir
    /// ve onu, başka ekranda olsa da, öne getirir. Öbür ekranın önündeki pencere bu yüzden değiştiyse
    /// eski öndeki pencere geri öne alınır; ardından odak, pencerenin kaybolduğu ekranda kalan en
    /// öndeki pencereye verilir.
    private func keepOtherDisplaysOrder() {
        guard enabled else { return }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let screens = NSScreen.screens.map { ($0.displayID, CGDisplayBounds($0.displayID)) }
        var order: [Ordered] = []
        for info in list where (info[kCGWindowLayer as String] as? Int) == 0 {
            guard let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary), frame.width > 120, frame.height > 120,
                  let display = screens.first(where: { $0.1.contains(CGPoint(x: frame.midX, y: frame.midY)) })?.0
            else { continue }
            order.append(Ordered(id: id, pid: pid, display: display))
        }
        let previous = lastOrder
        lastOrder = order
        guard screens.count > 1, !previous.isEmpty, NSEvent.pressedMouseButtons == 0 else { return }
        let current = Set(order.map(\.id))
        for gone in previous where !current.contains(gone.id) {
            for (display, _) in screens where display != gone.display {
                guard let before = previous.first(where: { $0.display == display }),
                      let now = order.first(where: { $0.display == display }),
                      now.pid == gone.pid, before.pid != gone.pid, before.id != now.id, current.contains(before.id)
                else { continue }
                onFocus?(before.pid, before.id)
                if let stay = order.first(where: { $0.display == gone.display }) {
                    let (pid, id) = (stay.pid, stay.id)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.onFocus?(pid, id) }
                }
                lastOrder = [] // Sıra değişti; bir sonraki bakış yeniden başlasın.
                return
            }
        }
    }

    /// Dock'un kenarına dayanan pencereleri Dock'un üstünde bitirir. Yalnızca kenara tam oturan
    /// pencereler (büyütme, yaslama): kullanıcının elle yerleştirdiği pencereye dokunulmaz. Fare
    /// düğmesi basılıyken (sürükleme, boyutlandırma) ve tam ekran alanında çalışmaz.
    private func trim() {
        guard enabled, !Self.reserved.isEmpty, NSEvent.pressedMouseButtons == 0 else { return }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        var seen: Set<CGWindowID> = []
        for info in list where (info[kCGWindowLayer as String] as? Int) == 0 {
            guard let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != ownPID,
                  let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary), frame.width > 200, frame.height > 200,
                  let screen = NSScreen.screens.first(where: { CGDisplayBounds($0.displayID).contains(CGPoint(x: frame.midX, y: frame.midY)) }),
                  let reserve = Self.reserved[screen.displayID]
            else { continue }
            seen.insert(id)
            if trimmed[id] == frame { continue } // Uygulama küçülmeyi reddetti: aynı karede ısrar edilmez.
            let visible = screen.visibleFrame
            let area = CGRect(x: visible.minX, y: mainHeight - visible.maxY, width: visible.width, height: visible.height)
            var target = frame
            switch reserve.edge {
            case .bottom:
                guard abs(frame.maxY - area.maxY) <= 3 else { continue }
                target.size.height = area.maxY - reserve.thickness - frame.minY
            case .left:
                guard abs(frame.minX - area.minX) <= 3 else { continue }
                target.origin.x = area.minX + reserve.thickness
                target.size.width = frame.maxX - target.minX
            case .right:
                guard abs(frame.maxX - area.maxX) <= 3 else { continue }
                target.size.width = area.maxX - reserve.thickness - frame.minX
            }
            guard target.width > 200, target.height > 200, !SceneSource.currentSpaceIsFullScreen(on: screen) else { continue }
            trimmed[id] = frame
            onTrim?(pid, id, target)
        }
        trimmed = trimmed.filter { seen.contains($0.key) }
    }

    /// Ekrandaki sıradan pencerelerin sahibi ve ekranı: değişmediyse liste yeniden kurulmaz.
    private func windowSignature() -> String {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var parts: [String] = []
        for info in list where (info[kCGWindowLayer as String] as? Int) == 0 {
            guard let pid = info[kCGWindowOwnerPID as String] as? Int,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary), frame.width > 80, frame.height > 80
            else { continue }
            let display = NSScreen.screens.first { CGDisplayBounds($0.displayID).contains(CGPoint(x: frame.midX, y: frame.midY)) }?.displayID ?? 0
            parts.append("\(pid):\(display)")
        }
        return Set(parts).sorted().joined(separator: ",") + "|" + NSScreen.screens.map { "\($0.displayID)\($0.frame)" }.joined()
    }

    private func refresh(force: Bool) {
        guard enabled else { return }
        let next = windowSignature()
        guard force || next != signature else { return }
        signature = next
        let screens = NSScreen.screens
        for (id, bar) in bars where !screens.contains(where: { $0.displayID == id }) {
            bar.panel.orderOut(nil)
            bars[id] = nil
        }
        var reserved: [CGDirectDisplayID: (edge: DockEdge, thickness: CGFloat)] = [:]
        for screen in screens {
            let config = config(for: screen)
            guard config.shown else {
                bars[screen.displayID]?.panel.orderOut(nil)
                bars[screen.displayID] = nil
                continue
            }
            let bar = bars[screen.displayID] ?? makeBar(screen: screen)
            bars[screen.displayID] = bar
            bar.show(entries(for: screen), edge: config.edge, screen: screen)
            if bar.panel.isVisible {
                let frame = bar.panel.frame
                // Panelin kalınlığı + kenar boşluğu (4) + pencereyle arasındaki boşluk (4).
                reserved[screen.displayID] = (config.edge, (config.edge.isVertical ? frame.width : frame.height) + 8)
            }
        }
        Self.reserved = reserved
    }

    private func makeBar(screen: NSScreen) -> Bar {
        let bar = Bar()
        let id = screen.displayID
        bar.view.onHover = { [weak self] item in self?.onHover?(item) }
        bar.view.onChoose = { [weak self] entry, frame in
            guard let self, let screen = NSScreen.screens.first(where: { $0.displayID == id }) else { return }
            self.onChoose?(entry, frame, screen)
        }
        return bar
    }

    /// Bir ekranın Dock paneli.
    private final class Bar {
        let panel: NSPanel
        let view = DockStripView(frame: .zero)
        private var shown: [String] = []
        private var shownFrame = CGRect.zero

        init() {
            panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            // Pencerelerin üstünde, önizleme ve menülerin altında (macOS Dock'unun düzeyi).
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)))
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.acceptsMouseMovedEvents = true
            panel.appearance = NSAppearance(named: .darkAqua)
            // Tam ekran alanlarına girmez: orada kenardan açılan şerit var.
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]

            let background = NSVisualEffectView()
            background.material = .hudWindow
            background.blendingMode = .behindWindow
            background.state = .active
            background.wantsLayer = true
            background.layer?.cornerRadius = 16
            background.layer?.cornerCurve = .continuous
            background.layer?.masksToBounds = true
            background.autoresizingMask = [.width, .height]
            view.autoresizingMask = [.width, .height]
            background.addSubview(view)
            panel.contentView = background
        }

        func show(_ list: [DockWatcher.Entry], edge: DockEdge, screen: NSScreen) {
            guard !list.isEmpty else {
                panel.orderOut(nil)
                shown = []
                return
            }
            let saved = UserDefaults(suiteName: "com.apple.dock")?.object(forKey: "tilesize") as? CGFloat ?? 48
            let available = (edge.isVertical ? screen.frame.height : screen.frame.width) - 40
            let separators = CGFloat(list.filter(\.separatorBefore).count)
            let padding: CGFloat = 8, spacing: CGFloat = 5
            let needed = CGFloat(list.count) * (saved + spacing) + separators * 13 + 2 * padding
            let iconSize = needed > available ? max(24, saved * available / needed) : saved
            let length = CGFloat(list.count) * (iconSize + spacing) + separators * 13 + 2 * padding
            // Menü çubuğunun altında kalsın: yan Dock görünür alana ortalanır.
            let area = edge.isVertical ? screen.visibleFrame.union(CGRect(x: screen.frame.minX, y: screen.visibleFrame.minY, width: screen.frame.width, height: screen.visibleFrame.height)) : screen.frame
            let target = edge.stripFrame(length: length, thickness: iconSize + 2 * padding, screen: area)

            let key = list.map { "\($0.bundleID ?? $0.title):\($0.isRunning):\($0.separatorBefore)" } + ["\(iconSize)", edge.rawValue]
            if key != shown || target != shownFrame {
                shown = key
                shownFrame = target
                panel.setFrame(target, display: false)
                panel.contentView?.frame = CGRect(origin: .zero, size: target.size)
                view.frame = CGRect(origin: .zero, size: target.size)
                view.configure(list, iconSize: iconSize, spacing: spacing, padding: padding, vertical: edge.isVertical,
                               scale: screen.backingScaleFactor, primaryHeight: NSScreen.screens.first?.frame.height ?? screen.frame.height)
            }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }
}

/// Berth'in Dock'u kullanılırken macOS'un Dock'unu gizler: otomatik gizleme açılır ve açılma
/// gecikmesi çok uzun yapılır (imleç kenarda bekleyince de çıkmaz). Gecikme `com.apple.dock`
/// tercihidir ve Dock yeniden başlayınca geçerli olur; otomatik gizleme `CoreDock` ile anında değişir.
///
/// Berth kapanırken Dock geri görünür (otomatik gizleme eski durumuna döner; gecikme yerinde kalır,
/// Dock yeniden başlatılmaz). Özellik kapatılınca gecikme silinir ve Dock bir kez yeniden başlatılır.
@MainActor
enum SystemDockHider {
    private typealias Get = @convention(c) () -> Bool
    private typealias Set = @convention(c) (Bool) -> Void
    private static let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW)
    private static let get: Get? = handle.flatMap { dlsym($0, "CoreDockGetAutoHideEnabled") }.map { unsafeBitCast($0, to: Get.self) }
    private static let set: Set? = handle.flatMap { dlsym($0, "CoreDockSetAutoHideEnabled") }.map { unsafeBitCast($0, to: Set.self) }

    private static let dock = "com.apple.dock" as CFString
    private static let delayKey = "autohide-delay" as CFString
    /// Gizlemeden önceki otomatik gizleme durumu ve gecikme (yoksa -1).
    private static let savedAutoHide = "systemDockAutoHideBefore"
    private static let savedDelay = "systemDockDelayBefore"
    private static let hiddenDelay = 100_000.0

    static var isHiding: Bool { UserDefaults.standard.object(forKey: savedAutoHide) != nil }

    static func hide() {
        guard let get, let set else { return }
        let defaults = UserDefaults.standard
        if defaults.object(forKey: savedAutoHide) == nil {
            defaults.set(get(), forKey: savedAutoHide)
            let before = (CFPreferencesCopyAppValue(delayKey, dock) as? NSNumber)?.doubleValue
            defaults.set(before ?? -1, forKey: savedDelay)
        }
        let current = (CFPreferencesCopyAppValue(delayKey, dock) as? NSNumber)?.doubleValue
        if current != hiddenDelay {
            CFPreferencesSetAppValue(delayKey, hiddenDelay as CFNumber, dock)
            CFPreferencesAppSynchronize(dock)
            restartDock()
            // Dock yeniden başlayınca otomatik gizleme yeniden yazılır.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { set(true) }
        }
        set(true)
    }

    /// Berth kapanırken: Dock eski otomatik gizleme durumuna döner (gizli değilse görünür).
    static func suspend() {
        guard isHiding, let set else { return }
        set(UserDefaults.standard.bool(forKey: savedAutoHide))
    }

    /// Özellik kapatıldı: her şey eski haline.
    static func restore() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: savedAutoHide) != nil else { return }
        let before = defaults.double(forKey: savedDelay)
        CFPreferencesSetAppValue(delayKey, before >= 0 ? before as CFNumber : nil, dock)
        CFPreferencesAppSynchronize(dock)
        let autoHide = defaults.bool(forKey: savedAutoHide)
        defaults.removeObject(forKey: savedAutoHide)
        defaults.removeObject(forKey: savedDelay)
        restartDock()
        set?(autoHide)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { set?(autoHide) }
    }

    private static func restartDock() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["Dock"]
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}
