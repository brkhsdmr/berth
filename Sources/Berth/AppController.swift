import AppKit
import Carbon.HIToolbox
import BerthCore
import OSLog

/// Kaplama paneli.
///
/// `.nonactivatingPanel`: uygulama öne geçmeden klavyeyi alır. Böylece açılış tam ekran
/// bir alandan masaüstüne atmaz, menü çubuğunda önceki uygulama kalır, kapanışta odak
/// iadesi gerekmez. Seviye Dock'un hemen altında: Mission Control'de olduğu gibi Dock
/// yerinde ve kullanılabilir kalır.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        acceptsMouseMovedEvents = true
        isExcludedFromWindowsMenu = true
        // .auxiliary olmadan başka uygulamanın tam ekran alanına girilemiyor (V1'de ölçüldü).
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle, .auxiliary, .canJoinAllApplications]
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
    }
}

@MainActor
final class AppController: NSObject, NSApplicationDelegate, SceneViewDelegate {
    private let log = Logger(subsystem: "io.github.brkhsdmr.berth", category: "App")

    private let store = ArrangementStore()
    private let settings = AppSettings()
    private lazy var settingsWindow = SettingsWindowController(
        store: store, settings: settings, layouts: layoutStore,
        layoutActions: LayoutActions(
            restore: { [weak self] layout in
                Task { @MainActor [weak self] in await self?.restoreLayout(layout) }
            },
            saveCurrent: { [weak self] in
                guard let self else { return }
                self.saveCurrentLayout(store: self.layoutStore)
            },
            isHotKeyFree: { [weak self] hotKey in self?.isHotKeyFree(hotKey) ?? false }
        )
    )
    private var layoutHotKeys: [GlobalHotKey] = []
    private let dockWatcher = DockWatcher()
    private lazy var dockPreview = DockPreviewController(thumbnails: thumbnails)
    private let fullScreenDock = FullScreenDockController()
    private let edgeGuard = FullScreenEdgeGuard()
    private let clamshell = ClamshellSleep()
    private let quickActions = QuickActionsPanel()
    /// Bu tarihe kadar başka uygulamanın öne gelmesi kaplamayı kapatmaz: pencere kapatırken
    /// uygulama bir an öne alınabiliyor, kullanıcı buradan ayrılmak istemedi.
    private var ignoreActivationUntil = Date.distantPast
    private let thumbnails = ThumbnailStore()
    private let wallpapers = WallpaperStore()
    private let panel = OverlayPanel()
    private let scene = SceneView()

    private var hotKey: GlobalHotKey?
    private var swapHotKey: GlobalHotKey?
    private let swapSoloKey = SoloKeyTrigger()
    private let cycleSoloKey = SoloKeyTrigger()
    let splitHandles = SplitHandles()
    let regionMenu = RegionMenu()
    let regionPalette = RegionPalette()
    let screenDocks = ScreenDocks()
    let regionDock = RegionPalette(mode: .dock)
    /// Dock'taki Berth simgesine tıklanınca odak geri verilecek uygulama.
    private var lastOtherApp: NSRunningApplication?
    private var registeredShortcut: Shortcut?
    private var statusItem: NSStatusItem?
    private var observers: [NSObjectProtocol] = []

    private var isOpen = false {
        didSet { trackpadGesture.setOverlayOpen(isOpen) }
    }
    private let trackpadGesture = TrackpadGestureTap()
    private let hotCorner = HotCornerMonitor()
    private let mouseTuner = MouseTuner()
    private let edgeSwitch = EdgeSwitchMonitor()
    private let remoteKeyboard = RemoteKeyboardMapping()
    private let scrollWheel = ScrollWheelTuner()
    private let layoutStore = WorkspaceLayoutStore()
    private var isClosing = false
    /// Tam ekrana alma ve sıralama sürerken imleç bizde: yeni açılış işi bozar.
    private var isPlacingSpace = false
    private var activeScreen: NSScreen?
    private var snapshot: SceneSnapshot?
    /// Normal masaüstündeki kullanılabilir alan. Tam ekran alanında Dock ve menü çubuğu
    /// yokken de aynısı kullanılır; yoksa açıldığı alana göre yığınların yeri değişirdi.
    private var desktopVisibleFrames: [CGDirectDisplayID: CGRect] = [:]

    // MARK: - Başlangıç

    func applicationWillTerminate(_ notification: Notification) {
        DockAutoHide.release()
        SystemDockHider.suspend()
        mouseTuner.shutdown()
        remoteKeyboard.shutdown()
        clamshell.shutdown()
        scrollWheel.shutdown()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        DockAutoHide.restoreAfterCrash()
        panel.contentView = scene
        scene.delegate = self
        scene.thumbnailProvider = { [weak self] in self?.thumbnails.image(for: $0) }

        thumbnails.isEnabled = { [weak self] in self?.previewsAvailable ?? false }
        settings.onWindowPreviewsChange = { [weak self] enabled in
            if enabled {
                Permissions.requestScreenRecording()
            } else {
                self?.thumbnails.clear()
            }
        }
        thumbnails.onImage = { [weak self] id, image in
            guard let self else { return }
            if self.isOpen { self.scene.updateThumbnail(id, image) }
            self.dockPreview.updateThumbnail(id, image)
        }
        dockWatcher.onChange = { [weak self] item in
            guard let self else { return }
            guard !self.isOpen, !self.isPlacingSpace else {
                DockTrace.log("yok sayildi: sahne acik=\(self.isOpen) yerlestirme=\(self.isPlacingSpace)")
                return
            }
            if self.settings.regionDockEnabled, let item, item.bundleID == Bundle.main.bundleIdentifier {
                self.dockPreview.dockItemChanged(nil)
                self.regionDock.dockHovered(item.frame)
                return
            }
            guard self.settings.dockPreviewsEnabled else { return }
            self.dockPreview.dockItemChanged(item)
        }
        dockPreview.liveItemFrame = { [weak self] in self?.dockWatcher.liveItemFrame() }
        dockPreview.liveDockFrame = { [weak self] in self?.dockWatcher.liveDockFrame() }
        dockPreview.onChoose = { [weak self] window in self?.activate(window) }
        dockPreview.onClose = { [weak self] window in
            guard let self else { return }
            Task { @MainActor in
                await self.closeWindow(window)
                self.dockPreview.refreshAfterClose()
            }
        }
        dockPreview.onAppAction = { [weak self] action, app in
            self?.perform(action, on: app)
        }
        settings.onDockPreviewsChange = { [weak self] enabled in
            guard let self else { return }
            if enabled || self.settings.regionDockEnabled || self.settings.berthDockEnabled { self.dockWatcher.start() } else { self.dockWatcher.stop() }
            if !enabled { self.dockPreview.hide() }
        }
        dockPreview.stripFrame = { [weak self] in self?.fullScreenDock.frame }
        dockPreview.keepDockOpen = { [weak self] in !SystemDockHider.isHiding && (self?.settings.keepDockOpenDuringPreview ?? false) }
        dockPreview.barFrames = { [weak self] in self?.screenDocks.frames ?? [] }
        dockPreview.orientationFor = { [weak self] screen in self?.screenDocks.edge(for: screen)?.rawValue }
        fullScreenDock.entries = { [weak self] in self?.dockWatcher.applicationEntries() ?? [] }
        fullScreenDock.liveDockFrame = { [weak self] in self?.dockWatcher.liveDockFrame() }
        fullScreenDock.isBlocked = { [weak self] in
            guard let self else { return true }
            if self.isOpen || self.isPlacingSpace || !(self.settings.dockPreviewsEnabled || self.settings.berthDockEnabled) { return true }
            return !self.settings.fullScreenDockInWindowsApp
                && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.windowsAppID
        }
        fullScreenDock.isMouseInPreview = { [weak self] in self?.dockPreview.isMouseInPanel ?? false }
        fullScreenDock.onHover = { [weak self] item in self?.dockPreview.dockItemChanged(item) }
        screenDocks.onHover = { [weak self] item in
            guard let self, !self.isOpen else { return }
            self.dockPreview.dockItemChanged(item)
        }
        fullScreenDock.onChoose = { [weak self] entry, frame, screen in
            guard let self else { return false }
            if self.settings.berthDockEnabled { return self.dockIconClicked(entry, frame: frame, screen: screen) }
            self.launchOrActivate(entry)
            return false
        }
        settings.onFullScreenDockChange = { [weak self] _ in self?.configureBerthDock() }
        screenDocks.systemEntries = { [weak self] in self?.dockWatcher.applicationEntries() ?? [] }
        screenDocks.appsWithWindows = { screen in
            Set(SceneSource.snapshot(for: screen, pinned: []).apps.filter { !$0.value.windows.isEmpty }.keys)
        }
        screenDocks.onFocus = { pid, id in _ = WindowActivator.focusOnly(pid: pid, windowID: id) }
        screenDocks.onTrim = { pid, id, target in
            guard let element = WindowActivator.windowElements(pid: pid)[id] else { return }
            Task { @MainActor in try? await WindowActivator.place(element, to: target) }
        }
        screenDocks.onChoose = { [weak self] entry, frame, screen in _ = self?.dockIconClicked(entry, frame: frame, screen: screen) }
        settings.onBerthDockChange = { [weak self] in self?.configureBerthDock() }
        configureBerthDock()
        settings.onWindowsAppEdgesChange = { [weak self] in self?.configureEdgeGuard() }
        clamshell.onStateChange = { [weak self] state, holding in
            self?.settings.clamshellHelperState = state
            self?.settings.clamshellHolding = holding
        }
        settings.onClamshellSleepChange = { [weak self] enabled in
            guard let self else { return }
            self.clamshell.configure(enabled: enabled, withoutDisplay: self.settings.clamshellWithoutDisplay, lidTimeoutMinutes: self.settings.clamshellLidTimeout)
        }
        settings.onClamshellApproval = { [weak self] in self?.clamshell.openApproval() }
        settings.onClamshellSleepNow = { [weak self] in self?.clamshell.sleepNow(reason: "ayarlardan") }
        clamshell.configure(enabled: settings.clamshellSleepEnabled, withoutDisplay: settings.clamshellWithoutDisplay, lidTimeoutMinutes: settings.clamshellLidTimeout)
        configureEdgeGuard()
        trackpadGesture.onAction = { [weak self] action in
            guard let self, !self.isOpen else { return }
            switch action {
            case .nothing: break
            case .scene:
                if !self.forwardToRemoteSession() { self.open() }
            case .appExpose:
                // Yakalama kararı bir an önce verildi; oturum o arada değiştiyse iş macOS'a geri döner.
                if !self.forwardToRemoteSession(.appWindows) { AppExpose.show() }
            case .missionControl:
                AppExpose.showMissionControl()
            }
        }
        trackpadGesture.onClose = { [weak self] in self?.close() }
        settings.onTrackpadGesturesChange = { [weak self] in
            guard let self else { return }
            self.trackpadGesture.configure(map: self.settings.trackpadGestures, system: self.settings.systemGestures)
        }
        trackpadGesture.configure(map: settings.trackpadGestures, system: settings.systemGestures)
        // Sistem Ayarları'nda hareket ayarı değişmiş olabilir.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == "com.apple.systempreferences" else { return }
            MainActor.assumeIsolated { self?.settings.refreshSystemGestures() }
        }
        hotCorner.onTrigger = { [weak self] in self?.toggle() }
        settings.onHotCornerChange = { [weak self] corner, delay in self?.hotCorner.configure(corner: corner, delay: delay) }
        hotCorner.configure(corner: settings.hotCorner, delay: settings.hotCornerDelay)
        mouseTuner.onChange = { [weak self] connected, statuses in
            self?.settings.connectedMice = connected
            self?.settings.mouseStatuses = statuses
        }
        settings.onMouseTuneChange = { [weak self] in
            guard let self else { return }
            self.mouseTuner.configure(self.settings.mouseTuneConfig)
        }
        mouseTuner.configure(settings.mouseTuneConfig)
        edgeSwitch.isBlocked = { [weak self] in
            guard let self else { return true }
            return self.isOpen || self.isPlacingSpace
        }
        settings.onEdgeSwitchChange = { [weak self] in
            guard let self else { return }
            self.edgeSwitch.configure(enabled: self.settings.edgeSwitchEnabled, band: self.settings.edgeSwitchBand, hold: self.settings.edgeSwitchHold)
        }
        edgeSwitch.configure(enabled: settings.edgeSwitchEnabled, band: settings.edgeSwitchBand, hold: settings.edgeSwitchHold)
        settings.onRemoteKeyboardLiftChange = { [weak self] enabled in self?.remoteKeyboard.configure(enabled: enabled) }
        remoteKeyboard.configure(enabled: settings.remoteKeyboardLift)
        settings.onScrollWheelChange = { [weak self] in
            guard let self else { return }
            self.scrollWheel.configure(enabled: self.settings.scrollWheelEnabled, lines: self.settings.scrollLines)
        }
        scrollWheel.configure(enabled: settings.scrollWheelEnabled, lines: settings.scrollLines)
        settings.onSwapShortcutChange = { [weak self] shortcut in
            guard let self else { return false }
            return self.settings.swapShortcutEnabled ? self.registerSwap(shortcut) : true
        }
        settings.onSwapShortcutEnabledChange = { [weak self] enabled in
            guard let self else { return }
            if enabled { _ = self.registerSwap(self.settings.swapShortcut) } else { self.swapHotKey = nil }
        }
        if settings.swapShortcutEnabled { _ = registerSwap(settings.swapShortcut) }
        swapSoloKey.action = { [weak self] in self?.swapSideWindows() }
        swapSoloKey.isAllowed = { !Self.keyboardGrabberInFront }
        settings.onSwapSoloKeyChange = { [weak self] key in self?.swapSoloKey.configure(key: key) }
        swapSoloKey.configure(key: settings.swapSoloKey)
        cycleSoloKey.action = { [weak self] in self?.cycleRegionWindows() }
        cycleSoloKey.isAllowed = { [weak self] in
            // Aynı tuş iki işe atanmışsa yer değiştirme kazanır.
            !Self.keyboardGrabberInFront && self?.settings.cycleSoloKey != self?.settings.swapSoloKey
        }
        settings.onCycleSoloKeyChange = { [weak self] key in self?.cycleSoloKey.configure(key: key) }
        cycleSoloKey.configure(key: settings.cycleSoloKey)
        splitHandles.states = { [weak self] in self?.splitStates() ?? [] }
        splitHandles.onSwap = { [weak self] display in
            guard let self, let context = self.splitContext(display: display) else { return }
            self.swapRegions(context.left, context.right, windows: context.windows)
        }
        splitHandles.onCycle = { [weak self] display, side in
            guard let self, let context = self.splitContext(display: display) else { return }
            self.cycleRegion(anchor: side == .left ? context.left : context.right, windows: context.windows)
        }
        splitHandles.onResize = { [weak self] display, x in
            guard let self, let context = self.splitContext(display: display) else { return }
            self.resizeRegions(left: context.leftMembers, right: context.rightMembers, to: context.split.resized(to: x))
        }
        splitHandles.onEven = { [weak self] display in
            guard let self, let context = self.splitContext(display: display) else { return }
            self.resizeRegions(left: context.leftMembers, right: context.rightMembers, to: context.split.resized(to: context.split.evenDivider))
        }
        regionMenu.snapshot = { [weak self] display in self?.regionSnapshot(display: display) }
        regionMenu.onSwap = { [weak self] display in self?.splitHandles.onSwap?(display) }
        regionMenu.onCycle = { [weak self] display, side in self?.splitHandles.onCycle?(display, side) }
        regionMenu.onRaise = { item in
            guard let element = WindowActivator.windowElements(pid: item.pid)[item.id] else { return }
            try? WindowActivator.raise(element, pid: item.pid)
        }
        regionMenu.onRatio = { [weak self] display, ratio in
            guard let self, let context = self.splitContext(display: display) else { return }
            let x = context.split.left.minX + ratio * (context.split.right.maxX - context.split.left.minX)
            self.resizeRegions(left: context.leftMembers, right: context.rightMembers, to: context.split.resized(to: x))
        }
        settings.onRegionMenuChange = { [weak self] in
            guard let self else { return }
            self.regionMenu.configure(enabled: self.settings.regionMenuEnabled)
        }
        regionMenu.configure(enabled: settings.regionMenuEnabled)
        for palette in [regionPalette, regionDock] {
            palette.info = { [weak self] display in
                guard let self, !Self.keyboardGrabberInFront, let context = self.splitContext(display: display) else { return nil }
                return RegionPalette.Info(left: context.leftMembers.count, right: context.rightMembers.count,
                                          leftFrame: context.split.left, rightFrame: context.split.right, evenX: context.split.evenDivider)
            }
            palette.isHidden = { [weak self] in (self?.isOpen ?? false) || Self.keyboardGrabberInFront }
            palette.onSwap = { [weak self] display in self?.splitHandles.onSwap?(display) }
            palette.onCycle = { [weak self] display, side in self?.splitHandles.onCycle?(display, side) }
            palette.onEven = { [weak self] display in self?.splitHandles.onEven?(display) }
        }
        settings.onRegionPaletteChange = { [weak self] in self?.configureRegionPalettes() }
        configureRegionPalettes()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            MainActor.assumeIsolated { self?.lastOtherApp = app }
        }
        settings.onSplitHandleChange = { [weak self] in self?.configureSplitHandles() }
        configureSplitHandles()
        settings.onShortcutChange = { [weak self] shortcut in
            guard let self else { return false }
            // Kısayol kapalıyken yalnızca kaydedilir; açılınca alınır.
            return self.settings.shortcutEnabled ? self.register(shortcut) : true
        }
        settings.onShortcutEnabledChange = { [weak self] enabled in
            guard let self else { return }
            if enabled {
                _ = self.register(self.settings.shortcut)
            } else {
                self.hotKey = nil
                self.registeredShortcut = nil
            }
        }
        if settings.dockPreviewsEnabled { dockWatcher.start() }
        wallpapers.onUpdate = { [weak self] id in
            guard let self, self.isOpen, let screen = self.activeScreen, screen.displayID == id else { return }
            self.scene.updateWallpaper(self.wallpapers.entry(for: screen))
        }

        if settings.shortcutEnabled, !register(settings.shortcut) {
            log.error("\(self.settings.shortcut.display, privacy: .public) kaydedilemedi; başka bir uygulama kullanıyor olabilir.")
        }
        installStatusItem()
        installObservers()
        layoutStore.onChange = { [weak self] in self?.registerLayoutHotKeys() }
        Compatibility.reportIfBroken()
        remoteBridge.onClientsChange = { [weak self] names in
            self?.settings.connectedRemotes = names
            self?.refreshRemoteDownCapture()
        }
        settings.onRemoteBridgeChange = { [weak self] enabled in
            guard let self else { return }
            self.updateBridgeListener()
        }
        settings.onRemoteTokenChange = { [weak self] token in
            self?.remoteBridge.updateToken(token)
            self?.inputShare.disconnect()
        }
        settings.onBlockedRemotesChange = { [weak self] names in
            self?.remoteBridge.updateBlocked(names)
            names.forEach { self?.inputShare.disconnect(named: $0) }
        }
        let share = inputShare
        let bridgeQueue = remoteBridge.queueForShare
        remoteBridge.onShareConnection = { connection, line, buffer, token, blocked in
            share.accept(connection, line: line, buffer: buffer, token: token, blocked: blocked, queue: bridgeQueue)
        }
        inputShare.onStateChange = { [weak self] state in self?.settings.inputShareState = state }
        inputShare.onRemoteChange = { [weak self] remote in self?.remoteKeyboard.forced = remote }
        inputShare.sides = { [weak self] in self?.settings.inputShareSideMap ?? [:] }
        inputShare.assignSide = { [weak self] name in self?.settings.assignInputShareSide(name) }
        settings.onInputShareChange = { [weak self] in self?.configureInputShare() }
        configureInputShare()
        registerLayoutHotKeys()
        Permissions.requestAccessibilityIfNeeded()
        refreshWallpaper()

        #if DEBUG
        installSnapTestHook()
        // Kenar geçişini betikten sınar: nesne "left" ya da "right".
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("io.github.brkhsdmr.berth.edgeSwitchTest"), object: nil, queue: .main
        ) { note in
            let side: EdgeSwitch.Side = (note.object as? String) == "left" ? .left : .right
            MainActor.assumeIsolated { EdgeSwitchMonitor.switchSpace(side) }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("io.github.brkhsdmr.berth.settings"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.showSettings() }
        }
        // Dock önizlemesini açar (ekran görüntüsü için); nesne uygulama kimliği, boşsa kapatır.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("io.github.brkhsdmr.berth.dockPreview"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let id = note.object as? String ?? ""
            MainActor.assumeIsolated {
                guard let self else { return }
                if id.isEmpty { self.dockPreview.holdOpen = false; self.dockPreview.hide(); return }
                guard let item = self.dockWatcher.item(bundleID: id) else { DockTrace.log("dock testi: \(id) yok"); return }
                self.dockPreview.holdOpen = true
                self.dockPreview.dockItemChanged(item)
            }
        }
        // Sahneyi açıp aramaya yazar (ekran görüntüsü için); nesne aranan söz, boşsa kapatır.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("io.github.brkhsdmr.berth.searchPreview"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let query = note.object as? String ?? ""
            MainActor.assumeIsolated {
                guard let self else { return }
                if query.isEmpty { self.close(); return }
                if !self.panel.isVisible { self.toggle() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.scene.debugSetQuery(query) }
            }
        }
        // Ayarlarda bir bölümü açar (ekran görüntüsü için); nesne bölümün adı.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("io.github.brkhsdmr.berth.settingsPage"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let page = note.object as? String
            MainActor.assumeIsolated {
                self?.showSettings()
                NotificationCenter.default.post(name: .showSettingsPage, object: page)
            }
        }
        // Uzak masaüstü köprüsünü sınamak için: bağlı Windows'a aç/kapat gönderir.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("io.github.brkhsdmr.berth.remoteToggle"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { DockTrace.log("uzak aç/kapat gönderildi: \(self?.remoteBridge.sendToggle() ?? false)") }
        }
        // Yalnızca okur: düzeni yakalayıp kayda yazar, hiçbir pencereyi taşımaz.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("io.github.brkhsdmr.berth.layoutCapture"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let layout = self?.captureLayout(named: "sinama") else { return }
                let apps = Set(layout.windows.map(\.appID)).count
                let small = layout.windows.filter { $0.frame.width < 100 }.count
                DockTrace.log("duzen yakalandi: \(layout.windows.count) pencere, \(apps) uygulama, kucultulmus \(layout.windows.filter(\.minimized).count), dar \(small)")
            }
        }
        #endif

        // Geliştirme ve doğrulama yolu: betiklerden aç/kapat.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("io.github.brkhsdmr.berth.toggle"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.toggle() }
        }
    }

    /// Uzak masaüstü uygulaması öndeyse tuşlar ona aittir (ör. emoji tuşu Windows'ta çalışsın).
    private static var keyboardGrabberInFront: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(keyboardGrabbers.contains) ?? false
    }

    /// Uzak masaüstü öndeyken yer değiştirme kısayolu bırakılır, sonra geri alınır.
    private func refreshSwapHotKey() {
        let wanted = settings.swapShortcutEnabled && !Self.keyboardGrabberInFront
        if wanted, swapHotKey == nil {
            _ = registerSwap(settings.swapShortcut)
        } else if !wanted, swapHotKey != nil {
            swapHotKey = nil
        }
    }

    /// Yer değiştirme kısayolu (kimlik 2); alınamazsa eskisi geri alınır.
    private func registerSwap(_ shortcut: Shortcut) -> Bool {
        let previous = swapHotKey == nil ? nil : settings.swapShortcut
        if Self.keyboardGrabberInFront {
            // Kaydedilir ama uzak masaüstünden çıkınca alınır.
            swapHotKey = nil
            return true
        }
        swapHotKey = nil
        let make: (Shortcut) -> GlobalHotKey? = { [weak self] value in
            GlobalHotKey(keyCode: value.keyCode, modifiers: value.carbonModifiers, id: 2) {
                MainActor.assumeIsolated { self?.swapSideWindows() }
            }
        }
        if let created = make(shortcut) {
            swapHotKey = created
            return true
        }
        if let previous { swapHotKey = make(previous) }
        return false
    }

    /// Ekrandaki sıradan bir pencere (önden arkaya sıralı listede).
    struct ScreenWindow: Equatable {
        let pid: pid_t
        let id: CGWindowID
        let frame: CGRect
        var title: String = ""
    }

    /// Etkin alandaki sıradan pencereler, önden arkaya (Berth'ünkiler hariç). İzin istemez.
    static func screenWindows() -> [ScreenWindow] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var windows: [ScreenWindow] = []
        for entry in info {
            guard entry[kCGWindowLayer as String] as? Int == 0,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let number = entry[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds)
            else { continue }
            windows.append(ScreenWindow(pid: pid, id: number, frame: frame, title: entry[kCGWindowName as String] as? String ?? ""))
        }
        return windows
    }

    /// Yer değiştirme ve katman geçişi için: odaktaki pencere, ekranı ve ekrandaki pencereler.
    private func focusedLayout() -> (focused: ScreenWindow, area: CGRect, windows: [ScreenWindow])? {
        guard Permissions.accessibility else {
            Toast.show(tx("Bunun için Erişilebilirlik izni gerekiyor.", "This needs Accessibility access."))
            return nil
        }
        if isOpen { close(animated: false) }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ownPID,
              let focusedAX = WindowActivator.focusedWindow(pid: app.processIdentifier)
        else {
            Toast.show(tx("Odakta bir pencere yok.", "No window is focused."))
            return nil
        }
        let focusedID = WindowActivator.focusedWindowID(pid: app.processIdentifier)
        let windows = Self.screenWindows()
        let focused = windows.first { $0.id == focusedID }
            ?? windows.first { $0.pid == app.processIdentifier && Self.sameFrame($0.frame, focusedAX.frame) }
            ?? ScreenWindow(pid: app.processIdentifier, id: 0, frame: focusedAX.frame)
        let center = CGPoint(x: focused.frame.midX, y: focused.frame.midY)
        guard let screen = NSScreen.screens.first(where: { CGDisplayBounds($0.displayID).contains(center) }) else { return nil }
        return (focused, Self.cgVisibleFrame(screen), windows)
    }

    /// AX öğeleri, pencere kimliğiyle; uygulama başına bir kez sorulur.
    private static func elements(for windows: [ScreenWindow]) -> [CGWindowID: AXUIElement] {
        var result: [CGWindowID: AXUIElement] = [:]
        for pid in Set(windows.map(\.pid)) {
            result.merge(WindowActivator.windowElements(pid: pid)) { first, _ in first }
        }
        return result
    }

    /// Odaktaki pencerenin bölgesi ile ekranın öbür yarısındaki bölge yer değiştirir.
    func swapSideWindows() {
        guard let layout = focusedLayout() else { return }
        let focused = layout.focused
        let others = layout.windows.filter { focused.id != 0 ? $0.id != focused.id : !Self.sameFrame($0.frame, focused.frame) }
        guard let index = SideSwap.partner(of: focused.frame, candidates: others.map(\.frame), workArea: layout.area) else {
            Toast.show(tx("Bu ekranda yan yana iki pencere bulunamadı.", "No two side-by-side windows on this screen."))
            return
        }
        swapRegions(focused, others[index], windows: layout.windows)
    }

    /// İki bölge (ayara göre yalnız üstteki pencereler) yer değiştirir. Katman sırası korunur,
    /// sola gelen bölgenin üstteki penceresi odağa alınır.
    func swapRegions(_ first: ScreenWindow, _ second: ScreenWindow, windows: [ScreenWindow]) {
        let whole = settings.swapWholeRegion
        // Önden arkaya: her bölgenin kendi sırası.
        let firstGroup = whole
            ? windows.filter { $0.id == first.id || (WindowRegion.belongs($0.frame, to: first.frame) && !WindowRegion.belongs($0.frame, to: second.frame)) }
            : [first]
        let secondGroup = whole
            ? windows.filter { $0.id == second.id || (WindowRegion.belongs($0.frame, to: second.frame) && !WindowRegion.belongs($0.frame, to: first.frame)) }
            : [second]
        let elements = Self.elements(for: firstGroup + secondGroup)
        let firstGoesLeft = second.frame.midX < first.frame.midX
        let fromFirst = first.frame, fromSecond = second.frame

        Task { @MainActor in
            var failures = 0
            for window in firstGroup {
                guard let element = elements[window.id] else { failures += 1; continue }
                do { try await WindowActivator.place(element, to: fromSecond) } catch { failures += 1 }
            }
            for window in secondGroup {
                guard let element = elements[window.id] else { failures += 1; continue }
                do { try await WindowActivator.place(element, to: fromFirst) } catch { failures += 1 }
            }
            // Taşımak katman sırasını değiştirmiyor; her pencereyi öne almak ise uygulama
            // etkinleştirmeleri yüzünden sırayı karıştırıyordu (öndeki Chrome arkaya düştü).
            // Yalnızca sola gelen bölgenin en üstteki penceresi odağa alınır.
            let leftGroup = firstGoesLeft ? firstGroup : secondGroup
            if let top = leftGroup.first, let element = elements[top.id] {
                try? WindowActivator.raise(element, pid: top.pid)
            }
            if failures > 0 {
                Toast.show(tx("\(failures) pencere taşınamadı.", "\(failures) window(s) couldn't be moved."))
            }
            self.splitHandles.refreshSoon()
        }
    }

    /// Odaktaki pencerenin bölgesinde en alttaki pencere öne alınır; tekrarlandıkça hepsi sırayla gelir.
    func cycleRegionWindows() {
        guard let layout = focusedLayout() else { return }
        cycleRegion(anchor: layout.focused, windows: layout.windows)
    }

    func cycleRegion(anchor: ScreenWindow, windows: [ScreenWindow]) {
        var stack = windows.filter { $0.id == anchor.id || WindowRegion.belongs($0.frame, to: anchor.frame) }
        if settings.cycleSameAppOnly { stack = stack.filter { $0.pid == anchor.pid } }
        guard stack.count > 1, let bottom = stack.last else {
            Toast.show(tx("Bu bölgede başka pencere yok.", "No other window in this area."))
            return
        }
        guard let element = WindowActivator.windowElements(pid: bottom.pid)[bottom.id] else {
            Toast.show(tx("Pencereye erişilemedi.", "Couldn't reach the window."))
            return
        }
        do {
            try WindowActivator.raise(element, pid: bottom.pid)
        } catch {
            Toast.show((error as? WindowActionError)?.description ?? String(describing: error))
        }
        splitHandles.refreshSoon()
    }

    private func configureRegionPalettes() {
        regionPalette.configure(enabled: settings.regionPaletteEnabled, hover: settings.regionPaletteHover)
        regionDock.configure(enabled: settings.regionDockEnabled, hover: settings.regionPaletteHover)
        if settings.regionDockEnabled { dockWatcher.start() } else if !settings.dockPreviewsEnabled, !settings.berthDockEnabled { dockWatcher.stop() }
    }

    /// Dock'taki Berth simgesine tıklandı: bölge menüsü açıksa yer değiştir, odağı geri ver.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard settings.regionDockEnabled, !isOpen else { return true }
        regionDock.performDockClick()
        let previous = lastOtherApp
        DispatchQueue.main.async {
            if NSApp.isActive, let previous, !previous.isTerminated { previous.activate() }
        }
        return false
    }

    /// Berth'in ekran Dock'ları, macOS Dock'unun gizlenmesi ve sahnenin ekran ayrımı.
    private func configureBerthDock() {
        SceneSource.currentDisplayOnly = settings.sceneCurrentDisplayOnly
        let on = settings.berthDockEnabled
        if on { dockWatcher.start() }
        if on, settings.berthDockHidesSystem { SystemDockHider.hide() } else { SystemDockHider.restore() }
        fullScreenDock.edgeFor = on ? { [weak self] screen in self?.screenDocks.edge(for: screen) } : nil
        fullScreenDock.entriesFor = on ? { [weak self] screen in self?.screenDocks.entries(for: screen) ?? [] } : nil
        if on || settings.fullScreenDockEnabled { fullScreenDock.start() } else { fullScreenDock.stop() }
        screenDocks.configure(enabled: on, configs: settings.berthDockConfigs)
        // Dock yeniden başladıysa listesi biraz sonra okunabilir olur.
        if on { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.screenDocks.refreshSoon() } }
    }

    /// Berth Dock'unda simgeye tıklandı: o ekrandaki (en öndeki) penceresi öne gelir. O ekranda penceresi
    /// yoksa orada yeni pencere açılır: çalışan uygulamada ⌘N menü öğesine basılır, kapalıysa uygulama
    /// açılır; pencere başka ekranda belirirse bu ekrana taşınır.
    private func dockIconClicked(_ entry: DockWatcher.Entry, frame: CGRect, screen: NSScreen) -> Bool {
        let snapshot = SceneSource.snapshot(for: screen, pinned: [])
        let windows = entry.bundleID.flatMap { snapshot.app($0) }?.windows ?? []
        dockPreview.hide()
        screenDocks.refreshSoon()
        if let window = windows.first {
            // Yalnızca bu ekrandaki pencere öne gelsin; olmuyorsa (başka masaüstü, küçültülmüş) olağan yol.
            if window.state == .minimized, WindowActivator.unminimize(pid: window.pid, windowID: window.id) {
                // Geri açılma canlandırması bitince yalnızca o pencere öne alınır.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    if !WindowActivator.focusOnly(pid: window.pid, windowID: window.id) { self?.activate(window) }
                }
                return false
            }
            let direct = window.state == .visible && WindowActivator.focusOnly(pid: window.pid, windowID: window.id)
            if !direct { activate(window) }
            return false
        }
        let area = Self.cgVisibleFrame(screen)
        let running = entry.bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
        if let running {
            // Var olan pencere (başka ekrandaki) taşınmasın: yalnızca bundan sonra açılan alınır.
            let existing = Set(WindowActivator.windowElements(pid: running.processIdentifier).keys)
            running.activate()
            // Etkinleşme biraz sürer; menü ondan sonra basılır.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                if !WindowActivator.openNewWindow(pid: running.processIdentifier) { self?.launchOrActivate(entry) }
                self?.bringNewWindow(of: entry, to: area, excluding: existing, attempts: 12)
            }
        } else {
            launchOrActivate(entry)
            bringNewWindow(of: entry, to: area, excluding: [], attempts: 40)
        }
        return false
    }

    /// Yeni açılan pencere hazır olunca (0,25 sn arayla denenir) istenen ekrana alınır.
    private func bringNewWindow(of entry: DockWatcher.Entry, to area: CGRect, excluding existing: Set<CGWindowID>, attempts: Int) {
        guard attempts > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            let app = entry.bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
            if let app, app.isActive, let focused = WindowActivator.focusedWindowID(pid: app.processIdentifier), !existing.contains(focused),
               WindowActivator.moveFocusedWindow(pid: app.processIdentifier, to: area) {
                self?.screenDocks.refreshSoon()
                return
            }
            self?.bringNewWindow(of: entry, to: area, excluding: existing, attempts: attempts - 1)
        }
    }

    private func configureInputShare() {
        inputShare.configure(enabled: settings.inputShareEnabled, clipboard: settings.inputShareClipboard)
        updateBridgeListener()
    }

    /// Köprü dinleyicisi hareket köprüsü ya da klavye-fare paylaşımı açıksa çalışır.
    private func updateBridgeListener() {
        if settings.remoteBridgeEnabled || settings.inputShareEnabled {
            remoteBridge.start(token: settings.remoteToken, blocked: settings.blockedRemotes)
        } else {
            remoteBridge.stop()
        }
    }

    private func configureSplitHandles() {
        splitHandles.configure(enabled: settings.splitHandleEnabled, position: settings.splitHandlePosition,
                               lineVisible: settings.splitHandleLineVisible)
    }

    private struct SplitContext {
        let split: SplitLayout
        let windows: [ScreenWindow]
        let left: ScreenWindow
        let right: ScreenWindow
        let leftMembers: [ScreenWindow]
        let rightMembers: [ScreenWindow]
    }

    /// Bir ekrandaki yan yana bölgeler; yoksa nil.
    private func splitContext(display: CGDirectDisplayID, windows all: [ScreenWindow]? = nil) -> SplitContext? {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == display }) else { return nil }
        let area = Self.cgVisibleFrame(screen)
        let windows = (all ?? Self.screenWindows()).filter { area.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        guard let split = SplitLayout.detect(frames: windows.map(\.frame), workArea: area),
              let leftIndex = split.leftMembers.first, let rightIndex = split.rightMembers.first
        else { return nil }
        return SplitContext(split: split, windows: windows, left: windows[leftIndex], right: windows[rightIndex],
                            leftMembers: split.leftMembers.map { windows[$0] }, rightMembers: split.rightMembers.map { windows[$0] })
    }

    /// Menü çubuğu bölge kontrolü için bir ekranın durumu.
    private func regionSnapshot(display: CGDirectDisplayID) -> RegionMenu.Snapshot? {
        guard !Self.keyboardGrabberInFront, let context = splitContext(display: display) else { return nil }
        func items(_ windows: [ScreenWindow]) -> [RegionMenu.Item] {
            windows.map { RegionMenu.Item(id: $0.id, pid: $0.pid, app: NSRunningApplication(processIdentifier: $0.pid)?.localizedName ?? "?", title: $0.title) }
        }
        let total = context.split.right.maxX - context.split.left.minX
        let ratio = total > 0 ? Double((context.split.dividerX - context.split.left.minX) / total) : 0.5
        return RegionMenu.Snapshot(display: display, left: items(context.leftMembers), right: items(context.rightMembers), ratio: ratio)
    }

    /// Bölme tutamaçları için her ekranın durumu. Sahne açıkken ve uzak masaüstü öndeyken yok.
    private func splitStates() -> [SplitHandles.State] {
        guard !isOpen, !Self.keyboardGrabberInFront else { return [] }
        let all = Self.screenWindows()
        return NSScreen.screens.compactMap { screen in
            guard let context = splitContext(display: screen.displayID, windows: all) else { return nil }
            func names(_ windows: [ScreenWindow]) -> String {
                var seen: [String] = []
                for window in windows {
                    let name = NSRunningApplication(processIdentifier: window.pid)?.localizedName ?? "?"
                    if !seen.contains(name) { seen.append(name) }
                }
                return seen.joined(separator: ", ")
            }
            return SplitHandles.State(displayID: screen.displayID, dividerX: context.split.dividerX,
                                      span: context.split.verticalSpan,
                                      leftCount: context.leftMembers.count, rightCount: context.rightMembers.count,
                                      leftNames: names(context.leftMembers), rightNames: names(context.rightMembers))
        }
    }

    /// Bölme çizgisi taşındı: iki bölgedeki tüm pencereler yeni karelere yerleşir.
    func resizeRegions(left: [ScreenWindow], right: [ScreenWindow], to frames: (left: CGRect, right: CGRect)) {
        let elements = Self.elements(for: left + right)
        Task { @MainActor in
            for window in left { if let element = elements[window.id] { try? await WindowActivator.place(element, to: frames.left) } }
            for window in right { if let element = elements[window.id] { try? await WindowActivator.place(element, to: frames.right) } }
            self.splitHandles.refreshSoon()
            self.regionMenu.refreshSoon()
            self.regionPalette.refreshSoon()
            self.regionDock.refreshSoon()
        }
    }

    private static func sameFrame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 3 && abs(a.minY - b.minY) < 3 && abs(a.width - b.width) < 3 && abs(a.height - b.height) < 3
    }

    /// Eski kısayol önce bırakılır; yenisi alınamazsa eskisi geri alınır.
    private func register(_ shortcut: Shortcut) -> Bool {
        let previous = registeredShortcut
        hotKey = nil
        let make: (Shortcut) -> GlobalHotKey? = { [weak self] value in
            GlobalHotKey(keyCode: value.keyCode, modifiers: value.carbonModifiers) {
                MainActor.assumeIsolated { self?.toggle() }
            }
        }
        if let created = make(shortcut) {
            hotKey = created
            registeredShortcut = shortcut
            return true
        }
        if let previous { hotKey = make(previous) }
        return false
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "square.stack.3d.up", accessibilityDescription: "Berth")
        // Sol tık sahneyi açar; üzerine gelince (ya da sağ tıkla) hızlı işlemler paneli açılır.
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
        if let button = item.button {
            quickActions.content = { [weak self] in self?.quickActionsContent() ?? QuickActionsPanel.Content(layouts: [], clamshellEnabled: false, clamshellHolding: false, clamshellWithoutDisplay: false, missingScreenRecording: false, missingAccessibility: false) }
            quickActions.perform = { [weak self] action in self?.performQuickAction(action) }
            quickActions.attach(to: button)
        }
    }

    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            quickActions.show()
            return
        }
        quickActions.hide()
        toggle()
    }

    private func installObservers() {
        let center = NSWorkspace.shared.notificationCenter
        // Dock'tan ya da ⌘Tab ile başka uygulamaya geçildiyse iş bitmiştir.
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            // Öne gelen biz isek (uzak masaüstünden klavyeyi almak için) sahne açık kalır.
            let activated = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if activated?.processIdentifier == ProcessInfo.processInfo.processIdentifier { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshSwapHotKey()
                self.refreshRemoteDownCapture()
                self.dockPreview.hide()
                self.fullScreenDock.hide()
                if self.isOpen, self.reclaimKeyboardIfBounced(activated) { return }
                if self.isOpen, Date() >= self.ignoreActivationUntil { self.close() }
            }
        })
        observers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.isOpen { self.close(animated: false) }
                self.fullScreenDock.hide()
                // Masaüstleri farklı duvar kağıdı kullanabilir; yakalama değil, dosya okuma.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    MainActor.assumeIsolated { self?.refreshWallpaper() }
                }
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.isOpen { self.close(animated: false) }
                self.wallpapers.invalidate()
                self.desktopVisibleFrames.removeAll()
            }
        })
    }

    // MARK: - Aç / kapat

    func toggle() {
        if isOpen { close() } else { open() }
    }

    private func currentScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// Sahnede kullanılan düzen. Demo modunda (debug) demo uygulamaları sırayla sabitlenir, kayıt değişmez.
    private var sceneArrangement: Arrangement {
        #if DEBUG
        if let demo = DemoMode.apps {
            return Arrangement(pinned: demo, sizes: store.arrangement.sizes.filter { demo.contains($0.key) })
        }
        #endif
        // Ana ekran dışındaki ekranlarda, o ekranda penceresi olmayan sabit uygulamalar gösterilmez
        // (Berth Dock'undaki kuralın aynısı); kayıtlı düzen değişmez.
        if SceneSource.currentDisplayOnly, NSScreen.screens.count > 1, let screen = activeScreen,
           screen.displayID != CGMainDisplayID(), let snapshot {
            var arrangement = store.arrangement
            arrangement.pinned = arrangement.pinned.filter { !(snapshot.app($0)?.windows.isEmpty ?? true) }
            return arrangement
        }
        return store.arrangement
    }

    private func open() {
        guard !isClosing, !isPlacingSpace else { return }
        dockPreview.hide()
        fullScreenDock.hide()
        let screen = currentScreen()
        activeScreen = screen

        store.update { arrangement in
            // Sabit uygulamalar kurulmamışsa, açık olanlardan başla.
            if arrangement.pinned.isEmpty {
                let current = SceneSource.snapshot(for: screen, pinned: [])
                arrangement.pinned = current.otherApps(pinned: []).map(\.id)
            }
        }
        let snapshot = SceneSource.snapshot(for: screen, pinned: store.arrangement.pinned)
        store.update { arrangement in
            for id in arrangement.pinned {
                arrangement.assignInitialSizeIfNeeded(id: id, windowCount: snapshot.app(id)?.windows.count ?? 0)
            }
        }
        self.snapshot = snapshot

        let usable = usableFrame(for: screen, snapshot: snapshot)
        panel.setFrame(screen.frame, display: false)
        scene.frame = CGRect(origin: .zero, size: screen.frame.size)
        scene.present(SceneContent(
            snapshot: snapshot,
            arrangement: sceneArrangement,
            usable: usable,
            screenOrigin: CGDisplayBounds(screen.displayID).origin,
            backingScale: screen.backingScaleFactor,
            wallpaper: wallpapers.entry(for: screen),
            previewsAvailable: previewsAvailable,
            showsOtherAppWindows: settings.otherAppsScrollEnabled,
            screenRecordingGranted: !settings.windowPreviewsEnabled || Permissions.screenRecording,
            accessibilityGranted: Permissions.accessibility
        ))

        panel.orderFrontOnActiveSpace()
        takeKeyboardIfGrabbed()
        panel.makeKey()
        panel.makeFirstResponder(scene)
        isOpen = true

        thumbnails.refresh(windowIDs: snapshot.apps.values.flatMap { $0.windows.map(\.id) })
        if wallpapers.entry(for: screen) == nil {
            wallpapers.prepare(for: screen, canCapture: previewsAvailable && !snapshot.currentSpaceIsFullScreen)
        }
    }

    func close(animated: Bool = true, flyingBack windowID: CGWindowID? = nil, destination: CGRect? = nil) {
        giveKeyboardBack()
        scheduleMemoryRelease()
        guard isOpen, !isClosing else { return }
        isClosing = true
        scene.dismiss(animated: animated, focus: windowID, destination: destination) { [weak self] in
            guard let self else { return }
            self.panel.orderOut(nil)
            self.scene.teardown()
            self.isOpen = false
            self.isClosing = false
        }
    }

    /// Kullanılabilir alan, görünüm uzayında: sol üst orijin.
    private func usableFrame(for screen: NSScreen, snapshot: SceneSnapshot) -> CGRect {
        let id = screen.displayID
        if !snapshot.currentSpaceIsFullScreen {
            desktopVisibleFrames[id] = screen.visibleFrame
        }
        let visible = desktopVisibleFrames[id] ?? screen.visibleFrame
        let frame = screen.frame
        return CGRect(
            x: visible.minX - frame.minX,
            y: frame.maxY - visible.maxY,
            width: visible.width,
            height: visible.height
        )
    }

    private var previewsAvailable: Bool {
        settings.windowPreviewsEnabled && Permissions.screenRecording
    }

    /// Duvar kağıdını hazırlar. Pencere görüntüsü burada alınmaz: ekran yakalama yalnızca kullanıcı
    /// sahneyi ya da Dock önizlemesini açınca yapılır, macOS'un kayıt göstergesi boşta tetiklenmez.
    private func refreshWallpaper() {
        let screen = currentScreen()
        let onFullScreen = SceneSource.currentSpaceIsFullScreen(on: screen)
        wallpapers.prepare(for: screen, canCapture: previewsAvailable && !onFullScreen)
    }

    // MARK: - SceneViewDelegate

    func sceneDidRequestDismiss() { close() }

    func scene(didChoose window: SceneWindow) {
        activate(window)
        // Başka masaüstüne gidiliyorsa önizleme eski yerine dönmemeli.
        close(animated: true, flyingBack: window.state == .visible ? window.id : nil)
    }

    private func activate(_ window: SceneWindow) {
        do {
            try WindowActivator.activateWindow(
                pid: window.pid,
                windowID: window.id,
                title: window.title,
                frame: window.frame,
                order: window.appIndex
            )
        } catch {
            log.error("Pencere etkinleştirilemedi: \(String(describing: error), privacy: .public)")
            // Erişilebilirlik izni yoksa en azından uygulama öne gelsin.
            try? WindowActivator.activateApp(pid: window.pid)
        }
    }

    func scene(didSnap window: SceneWindow, to position: SnapPosition) {
        guard let screen = activeScreen, let snapshot else { return }
        let usable = usableFrame(for: screen, snapshot: snapshot)
        let origin = CGDisplayBounds(screen.displayID).origin
        let target = position.frame(in: usable.offsetBy(dx: origin.x, dy: origin.y))

        // Önizleme, pencerenin gideceği yere uçar.
        close(animated: true, flyingBack: window.id, destination: target.offsetBy(dx: -origin.x, dy: -origin.y))
        Task { @MainActor [weak self] in
            await self?.snap(window, to: target, label: position.label)
        }
    }

    private func snap(_ window: SceneWindow, to target: CGRect, label: String) async {
        do {
            try await bringWithinReach(window)
            try await WindowActivator.placeWindow(
                pid: window.pid, title: window.title, frame: window.frame,
                order: window.appIndex, to: target
            )
            try await WindowActivator.raiseWindow(
                pid: window.pid, title: window.title, frame: target, order: window.appIndex
            )
        } catch {
            let reason = (error as? WindowActionError)?.description ?? String(describing: error)
            log.error("\(label, privacy: .public) başarısız: \(reason, privacy: .public)")
            Toast.show(reason)
            #if DEBUG
            try? reason.write(toFile: NSTemporaryDirectory() + "berth-last-snap-error.txt", atomically: true, encoding: .utf8)
            #endif
        }
    }

    /// Pencere sıradaki ekrana, o ekrandaki göreli yeri ve boyutuyla taşınır.
    func scene(didMoveToNextDisplay window: SceneWindow) {
        let screens = NSScreen.screens
        guard screens.count > 1 else { return }
        let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
        let sourceIndex = screens.firstIndex { CGDisplayBounds($0.displayID).contains(center) } ?? 0
        let source = screens[sourceIndex], destination = screens[(sourceIndex + 1) % screens.count]
        let from = Self.cgVisibleFrame(source), to = Self.cgVisibleFrame(destination)
        let width = min(window.frame.width, to.width), height = min(window.frame.height, to.height)
        let rx = from.width > window.frame.width ? (window.frame.minX - from.minX) / (from.width - window.frame.width) : 0
        let ry = from.height > window.frame.height ? (window.frame.minY - from.minY) / (from.height - window.frame.height) : 0
        let target = CGRect(
            x: to.minX + max(0, min(1, rx)) * (to.width - width),
            y: to.minY + max(0, min(1, ry)) * (to.height - height),
            width: width, height: height
        ).integral
        close()
        Task { @MainActor [weak self] in
            await self?.snap(window, to: target, label: tx("Diğer ekrana taşı", "Move to next display"))
        }
    }

    /// Ekranın Dock ve menü çubuğu dışındaki alanı, pencere koordinatlarında (sol üst orijin).
    private static func cgVisibleFrame(_ screen: NSScreen) -> CGRect {
        let mainHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let visible = screen.visibleFrame
        var area = CGRect(x: visible.minX, y: mainHeight - visible.maxY, width: visible.width, height: visible.height)
        // Berth'in Dock'u macOS'un görünür alanına yansımaz; yeri buradan düşülür.
        if let reserve = ScreenDocks.reserved[screen.displayID] {
            switch reserve.edge {
            case .bottom: area.size.height -= reserve.thickness
            case .left: area.origin.x += reserve.thickness; area.size.width -= reserve.thickness
            case .right: area.size.width -= reserve.thickness
            }
        }
        return area
    }

    func scene(didToggleFullScreen window: SceneWindow, entering: Bool) {
        close()
        Task { @MainActor [weak self] in
            await self?.toggleFullScreen(window, entering: entering)
        }
    }

    private func toggleFullScreen(_ window: SceneWindow, entering: Bool) async {
        do {
            try await bringWithinReach(window)
            if entering {
                try await WindowActivator.enterFullScreen(
                    pid: window.pid, title: window.title, frame: window.frame, order: window.appIndex
                )
            } else {
                try await WindowActivator.leaveFullScreen(
                    pid: window.pid, title: window.title, frame: window.frame, order: window.appIndex
                )
            }
        } catch {
            report(error)
        }
    }

    func scene(didClose window: SceneWindow) {
        Task { @MainActor [weak self] in
            await self?.closeWindow(window)
        }
    }

    /// Kaplama açık kalır; pencere küçültülmüş olarak yerinde görünür.
    func scene(didMinimize window: SceneWindow) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.ignoreActivationUntil = Date().addingTimeInterval(1.5)
            do {
                try await WindowActivator.minimizeWindow(
                    pid: window.pid, title: window.title, frame: window.frame, order: window.appIndex
                )
            } catch {
                self.report(error)
                return
            }
            // Küçültme canlandırması bitince yenile; yoksa pencere hâlâ görünür sayılır.
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard self.isOpen, !self.isClosing, let screen = self.activeScreen else { return }
            let fresh = SceneSource.snapshot(for: screen, pinned: self.store.arrangement.pinned)
            self.snapshot = fresh
            self.scene.applySnapshot(fresh)
        }
    }

    /// Kaplama açık kalır: kullanıcı buradan ayrılmak istemedi. İki istisna var, ikisinde de
    /// kullanıcı pencereye götürülür: kapanmadıysa (kaydet sorusu kaplamanın altında kalırdı)
    /// ya da tam ekran pencere erişilebilirlik listesinde yoksa.
    private func closeWindow(_ window: SceneWindow) async {
        ignoreActivationUntil = Date().addingTimeInterval(1.5)
        do {
            try await WindowActivator.closeWindow(
                pid: window.pid, title: window.title, frame: window.frame, order: window.appIndex
            )
        } catch WindowActionError.windowNotFound where window.state != .visible {
            close(animated: false)
            do {
                try await bringWithinReach(window)
                try await WindowActivator.closeWindow(
                    pid: window.pid, title: window.title, frame: window.frame, order: window.appIndex
                )
            } catch {
                report(error)
            }
            return
        } catch {
            report(error)
            return
        }

        for _ in 0..<10 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if !Self.windowExists(window.id) { break }
        }
        if Self.windowExists(window.id) {
            close(animated: false)
            activate(window)
            return
        }
        guard isOpen, !isClosing, let screen = activeScreen else { return }
        let fresh = SceneSource.snapshot(for: screen, pinned: store.arrangement.pinned)
        snapshot = fresh
        scene.applySnapshot(fresh)
    }

    /// Şeritteki simgeye tıklama: Dock'taki gibi öne getirir, kapalıysa açar.
    private func launchOrActivate(_ entry: DockWatcher.Entry) {
        guard let url = entry.url else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            guard let error else { return }
            let message = tx("\(entry.title) açılamadı: \(error.localizedDescription)", "Couldn't open \(entry.title): \(error.localizedDescription)")
            DispatchQueue.main.async { MainActor.assumeIsolated { Toast.show(message) } }
        }
    }

    /// Öndeki pencere listedeki bir RDP oturumuysa hareketi oradaki Windows sahnesine iletir.
    ///
    /// Windows App klavyeyi uzak bilgisayara geçirir; oradaki uygulama Ctrl+Alt+Shift+Space'i dinliyor.
    /// Oturum adı pencere başlığından okunur (Erişilebilirlik): Ekran Kaydı izni gerekmez.
    /// Uzak masaüstü uygulamaları öndeyken klavyeyi kendileri yakalayıp uzak bilgisayara gönderir
    /// (Windows App'te ölçüldü: ok tuşları sahneye ulaşmadı). Sahne açıkken uygulamamız öne alınır,
    /// kapanınca önceki uygulama geri gelir.
    private static let keyboardGrabbers: Set<String> = [
        "com.microsoft.rdc.macos", "com.microsoft.rdc.osx.beta", "com.vmware.horizon",
        "com.parallels.desktop.console", "com.citrix.receiver.icaviewer.mac", "com.teamviewer.TeamViewer",
    ]
    private var keyboardOwner: NSRunningApplication?
    private var keyboardTakenAt: Date?
    private var keyboardReclaims = 0
    private var memoryRelease: DispatchWorkItem?
    let remoteBridge = RemoteBridge()
    let inputShare = InputShare()

    private func configureEdgeGuard() {
        edgeGuard.configure(dock: !settings.fullScreenDockInWindowsApp, menuBar: !settings.fullScreenMenuBarInWindowsApp)
    }

    private func takeKeyboardIfGrabbed() {
        guard let front = NSWorkspace.shared.frontmostApplication,
              let id = front.bundleIdentifier, Self.keyboardGrabbers.contains(id)
        else { return }
        keyboardOwner = front
        keyboardTakenAt = Date()
        keyboardReclaims = 0
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Windows App tam ekrandayken imleç sol üst köşedeyse (sıcak köşe) uygulama, Berth öne
    /// geçer geçmez kendini yeniden öne alıyor ve sahne kapanıyordu (harici fareyle, 27.2). Klavye
    /// alındıktan sonraki kısa sürede o uygulamanın kendiliğinden öne gelmesi geri alınır.
    private func reclaimKeyboardIfBounced(_ activated: NSRunningApplication?) -> Bool {
        guard let owner = keyboardOwner, let activated, activated.processIdentifier == owner.processIdentifier,
              let takenAt = keyboardTakenAt, Date().timeIntervalSince(takenAt) < 1.0, keyboardReclaims < 3
        else { return false }
        keyboardReclaims += 1
        DockTrace.log("klavye geri alindi: \(activated.localizedName ?? "?")")
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()
        panel.makeFirstResponder(scene)
        return true
    }

    private func giveKeyboardBack() {
        guard let owner = keyboardOwner else { return }
        keyboardOwner = nil
        // Seçilen pencere öne gelecekse ona dokunulmaz; yalnızca hâlâ biz öndeysek geri verilir.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier else { return }
            owner.activate()
        }
    }

    /// Sahne kapandıktan bir süre sonra pencere görüntüleri bırakılır: yeniden açılışta zaten
    /// tazeleniyorlar, beklerken 20–50 MB tutuyorlardı. Kısa aralıkla yeniden açılırsa önbellek kalır.
    private func scheduleMemoryRelease() {
        memoryRelease?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isOpen, !self.dockPreview.isVisible else { return }
                self.thumbnails.clear()
            }
        }
        memoryRelease = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: work)
    }

    /// Windows App'te ayarlardaki adı taşıyan oturum öndeyse hareket oradaki uygulamaya gider.
    /// Tuşla iletmek çalışmadı (Windows App yapay değiştirici tuşları geçirmiyor); Windows'taki
    /// uygulama bu Mac'e bağlanır ve komut o bağlantıdan gider (`RemoteBridge`).
    private func forwardToRemoteSession(_ command: RemoteBridge.Command = .toggle) -> Bool {
        guard let title = frontRemoteSessionTitle() else { return false }
        let names = settings.remoteSessionList
        if names.isEmpty {
            // Adlar verilmemişse: yalnızca bu Mac'e bağlı bir Windows'un oturumu. Uygulamanın
            // olmadığı oturumlarda (başka bir bilgisayar) hareket Mac'in sahnesini açar.
            guard remoteBridge.send(command, matchingTitle: title, aliases: settings.remoteSessionAliases) else { return false }
        } else {
            guard names.contains(where: { title.localizedCaseInsensitiveContains($0) }) else { return false }
            guard remoteBridge.send(command) else {
                Toast.show(tx("Windows'taki Berth bu Mac'e bağlı değil.", "Berth on Windows isn't connected to this Mac."))
                return true
            }
        }
        DockTrace.log("hareket RDP oturumuna iletildi (\(command.rawValue)): \(title)")
        return true
    }

    /// Windows App öndeyse öndeki oturumun başlığı.
    private func frontRemoteSessionTitle() -> String? {
        guard settings.remoteBridgeEnabled,
              let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier == Self.windowsAppID
        else { return nil }
        return WindowActivator.focusedWindowTitle(pid: app.processIdentifier)
    }

    private static let windowsAppID = "com.microsoft.rdc.macos"
    private var remoteCaptureTimer: Timer?

    /// Aşağı kaydırma, öndeki oturum Berth'ün bağlı olduğu bir bilgisayarsa alınır; değilse
    /// App Exposé macOS'ta kalır. Karar hareketten önce verilmeli: Windows App öndeyken oturumlar
    /// arasında geçiş uygulama değişikliği sayılmadığı için yarım saniyede bir yenilenir.
    private func refreshRemoteDownCapture() {
        let windowsAppInFront = settings.remoteBridgeEnabled && !settings.connectedRemotes.isEmpty
            && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.windowsAppID
        var captures = false
        if windowsAppInFront, let title = frontRemoteSessionTitle() {
            let names = settings.remoteSessionList
            captures = names.isEmpty
                ? remoteBridge.reaches(matchingTitle: title, aliases: settings.remoteSessionAliases)
                : names.contains(where: { title.localizedCaseInsensitiveContains($0) })
        }
        trackpadGesture.setCapturesDown(captures)
        if windowsAppInFront, remoteCaptureTimer == nil {
            remoteCaptureTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRemoteDownCapture() }
            }
        } else if !windowsAppInFront {
            remoteCaptureTimer?.invalidate()
            remoteCaptureTimer = nil
        }
    }

    private func perform(_ action: DockAppAction, on app: SceneApp) {
        if action == .removeFromDock {
            Task { @MainActor in
                guard await DockKeep.remove(bundleID: app.id) else {
                    Toast.show(tx("Dock'tan çıkarılamadı.", "Couldn't remove it from the Dock."))
                    return
                }
                if app.isRunning {
                    Toast.show(tx("\(app.name) Dock'tan çıkarıldı; simgesi uygulama kapanınca gider.", "\(app.name) was removed from the Dock; its icon goes away when the app quits."))
                }
            }
            return
        }
        guard let pid = app.pid else { return }
        do {
            switch action {
            case .hide: try WindowActivator.hideApp(pid: pid)
            case .show: NSRunningApplication(processIdentifier: pid)?.unhide()
            case .quit: try WindowActivator.quitApp(pid: pid)
            case .removeFromDock: break
            }
        } catch {
            report(error)
        }
    }

    private static func windowExists(_ id: CGWindowID) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]] ?? []
        return !list.isEmpty
    }

    private func report(_ error: Error) {
        let reason = (error as? WindowActionError)?.description ?? String(describing: error)
        log.error("Pencere eylemi başarısız: \(reason, privacy: .public)")
        Toast.show(reason)
    }

    func scene(didDrop window: SceneWindow, before: UInt64?) {
        guard let screen = activeScreen else { return }
        isPlacingSpace = true
        close()
        Task { @MainActor [weak self] in
            await self?.placeInSpaces(window, before: before, on: screen)
            self?.isPlacingSpace = false
        }
    }

    private func isFullScreenSpace(_ id: UInt64?, on screen: NSScreen) -> Bool {
        guard let id else { return false }
        return SceneSource.managedDisplay(for: screen)?.spaces.first { $0.id == id }?.isFullScreen ?? false
    }

    private func placeInSpaces(_ window: SceneWindow, before: UInt64?, on screen: NSScreen) async {
        do {
            var spaceID = window.spaceID
            if !isFullScreenSpace(spaceID, on: screen) {
                try await bringWithinReach(window)
                try await WindowActivator.enterFullScreen(
                    pid: window.pid, title: window.title, frame: window.frame, order: window.appIndex
                )
                spaceID = nil
                for _ in 0..<50 {
                    let current = SkyLight.spaces(forWindow: window.id).first
                    if isFullScreenSpace(current, on: screen) {
                        spaceID = current
                        break
                    }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                guard spaceID != nil else {
                    throw WindowActionError.unsupported(tx("Pencere tam ekrana geçmedi; bu uygulama desteklemiyor olabilir.", "The window didn't enter full screen; this app may not support it."))
                }
                // Tam ekran geçiş animasyonu sürerken Mission Control açılmıyor.
                try? await Task.sleep(nanoseconds: 900_000_000)
            }
            guard let spaceID else { return }
            try await MissionControlDriver.moveSpace(spaceID, before: before, on: screen)
        } catch let error as WindowActionError {
            log.error("Tam ekrana alınamadı: \(error.description, privacy: .public)")
            Toast.show(error.description)
        } catch {
            log.error("Alan sırası değiştirilemedi: \(String(describing: error), privacy: .public)")
            Toast.show(tx("Pencere tam ekran oldu ama istediğin yere taşınamadı. Mission Control'den elle taşıyabilirsin.", "The window went full screen but couldn't be moved where you wanted. You can move it in Mission Control."))
        }
    }

    /// Başka alandaki pencere Erişilebilirlik listesinde olmayabilir (V1'de ölçüldü):
    /// önce oraya gidilir, kayma bitince iş yapılır.
    private func bringWithinReach(_ window: SceneWindow) async throws {
        switch window.state {
        case .visible, .minimized:
            return
        case .otherSpace, .fullScreen, .hidden:
            try WindowActivator.activateWindow(
                pid: window.pid, windowID: window.id, title: window.title,
                frame: window.frame, order: window.appIndex
            )
            for _ in 0..<25 where !WindowActivator.isOnActiveSpace(window.id) {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            // Pencere listede görününce kayma henüz bitmiş olmuyor; bu sırada yazılan
            // tam ekrandan çıkma ve konum sessizce kayboluyor.
            try? await Task.sleep(nanoseconds: 800_000_000)
        }
    }

    func scene(didChooseApp app: SceneApp) {
        if let pid = app.pid {
            // Penceresiz çalışan uygulama: "reopen" isteği kendi penceresini getirir.
            if let url = app.bundleURL {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
            } else {
                try? WindowActivator.activateApp(pid: pid)
            }
        } else if let url = app.bundleURL {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                if let error {
                    Logger(subsystem: "io.github.brkhsdmr.berth", category: "App")
                        .error("Uygulama açılamadı: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        close()
    }

    func scene(didLaunchApp url: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error {
                Logger(subsystem: "io.github.brkhsdmr.berth", category: "App")
                    .error("Uygulama açılamadı: \(error.localizedDescription, privacy: .public)")
            }
        }
        close()
    }

    func scene(didChooseSpace space: SceneSpace) {
        guard let current = snapshot?.spaces.first(where: { $0.isCurrent }) else { return }
        if space.id == current.id {
            close()
            return
        }
        let offset = space.index - current.index
        close(animated: false)
        SpaceSwitcher.move(by: offset)
    }

    func sceneDidRequestScreenRecordingSettings() {
        Permissions.openScreenRecordingSettings()
        close()
    }

    func sceneDidRequestAccessibilitySettings() {
        Permissions.openAccessibilitySettings()
        close()
    }

    func scene(changeArrangement change: (inout Arrangement) -> Void) {
        store.update(change)
        if let snapshot, let screen = activeScreen {
            scene.applyArrangement(sceneArrangement, usable: usableFrame(for: screen, snapshot: snapshot))
        }
    }
}

#if DEBUG
extension AppController {
    /// Yalnızca debug derlemede: yaslamayı betikten sınar. Girdi "komut|başlık parçası";
    /// komut bir `SnapPosition` ya da pencereyi tam ekrana alan "enterFullScreen".
    fileprivate func installSnapTestHook() {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("io.github.brkhsdmr.berth.snapTest"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let input = note.object as? String else { return }
            MainActor.assumeIsolated { self?.runSnapTest(input) }
        }
    }

    private func runSnapTest(_ input: String) {
        let parts = input.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        if parts[0] == "space", let offset = Int(parts[1]) {
            SpaceSwitcher.move(by: offset)
            return
        }
        if parts[0] == "strip" {
            fullScreenDock.showForTesting()
            return
        }
        if parts[0] == "settings" {
            showSettings()
            return
        }
        let screen = NSScreen.screens[0]
        let snapshot = SceneSource.snapshot(for: screen, pinned: [])
        guard let window = snapshot.apps.values.flatMap(\.windows).first(where: { $0.title.contains(parts[1]) }) else {
            NSLog("snapTest: pencere yok: \(parts[1])")
            return
        }
        if parts[0] == "fsOn" || parts[0] == "fsOff" {
            Task { @MainActor in await self.toggleFullScreen(window, entering: parts[0] == "fsOn") }
            return
        }
        if parts[0] == "activate" {
            activate(window)
            return
        }
        if parts[0] == "close" {
            Task { @MainActor in await self.closeWindow(window) }
            return
        }
        if parts[0] == "enterFullScreen" {
            Task { @MainActor in
                try? await WindowActivator.enterFullScreen(pid: window.pid, title: window.title, frame: window.frame, order: window.appIndex)
            }
            return
        }
        // "place:2": verilen sıradaki alanın soluna, "place:end": en sağa.
        if parts[0].hasPrefix("place:") {
            // Yalnızca tam ekran pencerenin kendi alanı hedef dışıdır; masaüstü hedef olabilir.
            let spaces = snapshot.spaces.filter { !($0.isFullScreen && $0.id == window.spaceID) }
            let before = Int(parts[0].dropFirst(6)).flatMap { $0 < spaces.count ? spaces[$0].id : nil }
            Task { @MainActor in
                let started = Date()
                self.isPlacingSpace = true
                await self.placeInSpaces(window, before: before, on: screen)
                self.isPlacingSpace = false
                try? String(Date().timeIntervalSince(started)).write(
                    toFile: NSTemporaryDirectory() + "berth-last-place-time.txt", atomically: true, encoding: .utf8
                )
            }
            return
        }
        guard let position = SnapPosition(rawValue: parts[0]) else { return }
        let visible = screen.visibleFrame
        let usable = CGRect(x: visible.minX, y: screen.frame.maxY - visible.maxY, width: visible.width, height: visible.height)
        Task { @MainActor in
            await self.snap(window, to: position.frame(in: usable), label: position.label)
        }
    }
}
#endif

// MARK: - Menü çubuğu: hızlı işlemler

extension AppController {
    /// Hızlı işlemler panelinin içeriği: her açılışta güncel durum.
    func quickActionsContent() -> QuickActionsPanel.Content {
        QuickActionsPanel.Content(
            layouts: layoutStore.layouts.map {
                QuickActionsPanel.Layout(name: $0.name, detail: tx("\($0.windows.count) pencere, \($0.savedAt.formatted(date: .abbreviated, time: .shortened))", "\($0.windows.count) windows, \($0.savedAt.formatted(date: .abbreviated, time: .shortened))"))
            },
            clamshellEnabled: settings.clamshellSleepEnabled,
            clamshellHolding: settings.clamshellHolding,
            clamshellWithoutDisplay: settings.clamshellWithoutDisplay,
            missingScreenRecording: settings.windowPreviewsEnabled && !Permissions.screenRecording,
            missingAccessibility: !Permissions.accessibility)
    }

    func performQuickAction(_ action: QuickActionsPanel.Action) {
        switch action {
        case .openScene: toggle()
        case .swapWindows: swapSideWindows()
        case .settings: showSettings()
        case .saveLayout: saveLayoutFromMenu()
        case .restoreLayout(let name):
            guard let layout = layoutStore.layouts.first(where: { $0.name == name }) else { return }
            if isOpen { close(animated: false) }
            Task { @MainActor [weak self] in await self?.restoreLayout(layout) }
        case .deleteLayout(let name):
            layoutStore.remove(named: name)
            Toast.show(tx("\(name) silindi.", "\(name) deleted."))
        case .sleepNow: clamshell.sleepNow(reason: "hızlı işlemlerden")
        case .toggleClamshell: settings.clamshellSleepEnabled.toggle()
        case .toggleClamshellWithoutDisplay: settings.clamshellWithoutDisplay.toggle()
        case .screenRecording: Permissions.openScreenRecordingSettings()
        case .accessibility: Permissions.openAccessibilitySettings()
        case .quit: NSApp.terminate(nil)
        }
    }

}

extension AppController {
    /// Her düzenin kısayolu ayrı kimlikle kaydedilir (100'den başlar).
    private func registerLayoutHotKeys() {
        layoutHotKeys = []
        for (index, layout) in layoutStore.layouts.enumerated() {
            guard let hotKey = layout.hotKey else { continue }
            let name = layout.name
            if let registered = GlobalHotKey(keyCode: hotKey.keyCode, modifiers: hotKey.modifiers, id: UInt32(100 + index), action: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let current = self.layoutStore.layouts.first(where: { $0.name == name }) else { return }
                    if self.isOpen { self.close(animated: false) }
                    Task { @MainActor [weak self] in await self?.restoreLayout(current) }
                }
            }) {
                layoutHotKeys.append(registered)
            }
        }
    }

    /// Düzen kısayolları geçici olarak bırakılıp denenir; sahne kısayolu ve başka uygulamalar çakışırsa alınamaz.
    private func isHotKeyFree(_ hotKey: WorkspaceLayout.HotKey) -> Bool {
        layoutHotKeys = []
        let free = GlobalHotKey(keyCode: hotKey.keyCode, modifiers: hotKey.modifiers, id: 99) {} != nil
        registerLayoutHotKeys()
        return free
    }

    func saveLayoutFromMenu() {
        if isOpen { close(animated: false) }
        askAndSaveLayout(store: layoutStore)
    }

    @objc func showSettings() {
        close(animated: false)
        settingsWindow.show()
    }
}
