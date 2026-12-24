import AppKit
import BerthCore
import QuartzCore

/// Tam ekranda Dock'un yerine açılan şerit.
///
/// macOS tam ekranda Dock'u her zaman açmıyor (ölçüldü: imleç kenardayken saniyelerce
/// açılmadı) ve Dock'u programla açmanın bilinen bir yolu yok. Şerit, Dock'un listesini
/// Erişilebilirlik'ten okur (Dock gizliyken de okunuyor), aynı sırayla gösterir. Üstüne
/// gelince aynı pencere önizlemesi açılır. Asıl Dock yine açılırsa şerit devreye girmez.
@MainActor
final class FullScreenDockController {
    var entries: (() -> [DockWatcher.Entry])?
    var liveDockFrame: (() -> CGRect?)?
    /// Kaplama açıkken ya da alan yerleştirilirken şerit açılmaz.
    var isBlocked: (() -> Bool)?
    var onHover: ((DockWatcher.Item?) -> Void)?
    /// Simgeye tıklandı (simgenin CGWindowList uzayındaki karesi ve ekranıyla). `true` dönerse şerit
    /// açık kalır (önizleme açıldı).
    var onChoose: ((DockWatcher.Entry, CGRect, NSScreen) -> Bool)?
    /// Berth'in ekran Dock'u açıkken: o ekranın kenarı (nil ise şerit o ekranda açılmaz) ve listesi.
    var edgeFor: ((NSScreen) -> DockEdge?)?
    var entriesFor: ((NSScreen) -> [DockWatcher.Entry])?
    /// Berth Dock'undaki rozetler ve sağ tık menüsü şeritte de.
    var badges: (() -> [String: String])?
    var menuFor: ((DockWatcher.Entry, NSScreen) -> NSMenu?)?
    private var shownScreen: NSScreen?
    /// İmleç önizleme panelindeyse şerit açık kalır.
    var isMouseInPreview: (() -> Bool)?

    private let panel: NSPanel
    private let view = DockStripView(frame: .zero)
    private var monitor: Any?
    private var pendingShow: Task<Void, Never>?
    private var leaveTimer: Timer?
    private var outsideSince: Date?

    private static let touchDelay: UInt64 = 120_000_000
    private static let leaveGrace: TimeInterval = 0.35

    var frame: CGRect? { panel.isVisible ? panel.frame : nil }

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // Önizleme paneliyle aynı seviye, sonra açılan önizleme üstte kalır.
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle, .auxiliary, .canJoinAllApplications]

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

        view.onHover = { [weak self] item in self?.onHover?(item) }
        view.menuFor = { [weak self] entry in
            guard let self, let screen = self.shownScreen else { return nil }
            return self.menuFor?(entry, screen)
        }
        view.onChoose = { [weak self] entry, frame in
            guard let self, let screen = self.shownScreen else { return }
            if self.onChoose?(entry, frame, screen) != true { self.hide() }
        }
    }

    // MARK: Kenar izleme

    /// Boşta iş yapmaz: yalnızca fare hareket edince tek bir karşılaştırma.
    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseMoved() }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        pendingShow?.cancel()
        hide()
    }

    private func mouseMoved() {
        guard !panel.isVisible, pendingShow == nil else { return }
        guard touchedScreen() != nil else { return }

        // İmleç kenara dayanınca olay gelmeyebilir; kısa bekleyip konuma yeniden bakılır.
        pendingShow = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.touchDelay)
            guard let self else { return }
            self.pendingShow = nil
            guard !Task.isCancelled, let screen = self.touchedScreen() else { return }
            self.showIfNeeded(on: screen)
        }
    }

    #if DEBUG
    /// Yalnızca sınama için: tam ekran koşulu olmadan açar.
    func showForTesting() {
        guard let screen = NSScreen.screens.first, let list = entries?(), !list.isEmpty else { return }
        show(list, on: screen)
    }
    #endif

    private func edge(for screen: NSScreen) -> DockEdge? {
        if let edgeFor { return edgeFor(screen) }
        return DockEdge(orientation: UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation"))
    }

    private func touchedScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }),
              let edge = edge(for: screen), edge.isTouched(by: mouse, screen: screen.frame)
        else { return nil }
        return screen
    }

    private func showIfNeeded(on screen: NSScreen) {
        guard isBlocked?() != true, SceneSource.currentSpaceIsFullScreen(on: screen) else { return }

        // Asıl Dock açıldıysa ona karışma.
        let bounds = CGDisplayBounds(screen.displayID)
        if let dock = liveDockFrame?(), bounds.intersection(dock).width > 10, bounds.intersection(dock).height > 10,
           bounds.contains(CGPoint(x: dock.midX, y: dock.midY)) {
            DockTrace.log("serit: asil Dock acik \(dock)")
            return
        }
        guard let list = entriesFor?(screen) ?? entries?(), !list.isEmpty else {
            DockTrace.log("serit: Dock listesi okunamadi")
            return
        }
        show(list, on: screen)
    }

    // MARK: Gösterme

    private func show(_ list: [DockWatcher.Entry], on screen: NSScreen) {
        guard let edge = edge(for: screen) else { return }
        shownScreen = screen
        let saved = UserDefaults(suiteName: "com.apple.dock")?.object(forKey: "tilesize") as? CGFloat ?? 48
        let available = (edge.isVertical ? screen.frame.height : screen.frame.width) - 40
        let separators = CGFloat(list.filter(\.separatorBefore).count)
        let padding: CGFloat = 8
        let spacing: CGFloat = 5
        let needed = CGFloat(list.count) * (saved + spacing) + separators * 13 + 2 * padding
        let iconSize = needed > available ? max(24, saved * available / needed) : saved

        let length = CGFloat(list.count) * (iconSize + spacing) + separators * 13 + 2 * padding
        let thickness = iconSize + 2 * padding
        let target = edge.stripFrame(length: length, thickness: thickness, screen: screen.frame)

        // Boş kareyle başlayan görünüm kendiliğinden büyümüyor; boyutu burada verilmezse fare olayları ulaşmaz.
        panel.contentView?.frame = CGRect(origin: .zero, size: target.size)
        view.frame = CGRect(origin: .zero, size: target.size)
        view.configure(list, iconSize: iconSize, spacing: spacing, padding: padding, vertical: edge.isVertical,
                       scale: screen.backingScaleFactor, primaryHeight: NSScreen.screens.first?.frame.height ?? screen.frame.height)

        view.setBadges(badges?() ?? [:])

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(reduceMotion ? target : edge.hiddenFrame(from: target, screen: screen.frame), display: false)
        panel.alphaValue = reduceMotion ? 0 : 1
        panel.orderFrontOnActiveSpace()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.12 : 0.18
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.9, 0.28, 1)
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = 1
        }
        DockTrace.log("serit acildi \(list.count) uygulama \(target)")

        outsideSince = nil
        leaveTimer?.invalidate()
        leaveTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkLeave() }
        }
    }

    func hide() {
        leaveTimer?.invalidate()
        leaveTimer = nil
        outsideSince = nil
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        view.clear()
        onHover?(nil)
    }

    private func checkLeave() {
        let inside = panel.frame.insetBy(dx: -10, dy: -10).contains(NSEvent.mouseLocation)
        if inside || isMouseInPreview?() == true {
            outsideSince = nil
            return
        }
        guard let since = outsideSince else {
            outsideSince = Date()
            return
        }
        if Date().timeIntervalSince(since) >= Self.leaveGrace { hide() }
    }
}

/// Şeridin içi: Dock sırasıyla simgeler, ayraçlar ve çalışma noktaları.
final class DockStripView: NSView {
    var onHover: ((DockWatcher.Item?) -> Void)?
    /// Tıklanan simge ve CGWindowList uzayındaki karesi.
    var onChoose: ((DockWatcher.Entry, CGRect) -> Void)?
    /// Sağ tık menüsü; nil ise sağ tık bir şey yapmaz.
    var menuFor: ((DockWatcher.Entry) -> NSMenu?)?
    /// Sürüklenip bırakılan simge: yeni komşuları (nil: uç). Verilmezse sürükleme kapalı.
    var onDrop: ((_ id: String, _ previous: String?, _ next: String?) -> Void)?
    /// Dock'un dışına bırakıldı: sabitlemesi kalkar.
    var onDropOutside: ((_ id: String) -> Void)?
    private(set) var isDragging = false
    private var pressPoint = CGPoint.zero
    private var vertical = false
    private let dropLine = CALayer()

    private struct Icon {
        var entry: DockWatcher.Entry
        var frame: CGRect
        var layer: CALayer
    }

    private var icons: [Icon] = []
    private var hovered: Int?
    private var pressed: Int?
    private var primaryHeight: CGFloat = 0
    private var scale: CGFloat = 2
    private var badgeLayers: [CALayer] = []
    private var badges: [String: String] = [:]
    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    func clear() {
        icons = []
        hovered = nil
        pressed = nil
        layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
    }

    func configure(_ list: [DockWatcher.Entry], iconSize: CGFloat, spacing: CGFloat, padding: CGFloat, vertical: Bool, scale: CGFloat, primaryHeight: CGFloat) {
        clear()
        self.primaryHeight = primaryHeight
        self.vertical = vertical
        self.scale = scale

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var cursor = padding
        for entry in list {
            if entry.separatorBefore {
                let line = CALayer()
                line.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.25).cgColor
                line.frame = vertical
                    ? CGRect(x: padding + 4, y: cursor + 5, width: iconSize - 8, height: 1)
                    : CGRect(x: cursor + 5, y: padding + 4, width: 1, height: iconSize - 8)
                layer?.addSublayer(line)
                cursor += 13
            }
            let rect = vertical
                ? CGRect(x: padding, y: cursor, width: iconSize, height: iconSize)
                : CGRect(x: cursor, y: padding, width: iconSize, height: iconSize)

            let icon = CALayer()
            icon.frame = rect
            icon.contentsGravity = .resizeAspect
            var imageRect = CGRect(x: 0, y: 0, width: iconSize * scale, height: iconSize * scale)
            icon.contents = entry.icon.cgImage(forProposedRect: &imageRect, context: nil, hints: nil)
            layer?.addSublayer(icon)

            if entry.isRunning {
                let dot = CALayer()
                dot.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.85).cgColor
                dot.cornerRadius = 2
                dot.frame = vertical
                    ? CGRect(x: rect.maxX + 2, y: rect.midY - 2, width: 4, height: 4)
                    : CGRect(x: rect.midX - 2, y: rect.maxY + 2, width: 4, height: 4)
                layer?.addSublayer(dot)
            }
            icons.append(Icon(entry: entry, frame: rect, layer: icon))
            cursor += iconSize + spacing
        }
        drawBadges()
        CATransaction.commit()
    }

    /// Bildirim rozetleri; değişmediyse yeniden çizilmez.
    func setBadges(_ next: [String: String]) {
        guard next != badges, !isDragging else { return }
        badges = next
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        drawBadges()
        CATransaction.commit()
    }

    private func drawBadges() {
        badgeLayers.forEach { $0.removeFromSuperlayer() }
        badgeLayers = []
        for icon in icons {
            guard let id = icon.entry.bundleID, let text = badges[id] else { continue }
            let height = max(13, icon.frame.height * 0.36)
            let font = NSFont.systemFont(ofSize: height * 0.68, weight: .semibold)
            let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
            let width = min(max(height, string.size().width + height * 0.6), icon.frame.width + 8)
            let pill = CALayer()
            pill.backgroundColor = NSColor.systemRed.cgColor
            pill.cornerRadius = height / 2
            pill.frame = CGRect(x: icon.frame.maxX - width + 4, y: icon.frame.minY - 4, width: width, height: height)
            let label = CATextLayer()
            label.contentsScale = scale
            label.string = string
            label.alignmentMode = .center
            label.truncationMode = .end
            let lineHeight = ceil(string.size().height)
            label.frame = CGRect(x: 2, y: (height - lineHeight) / 2, width: width - 4, height: lineHeight)
            pill.addSublayer(label)
            layer?.addSublayer(pill)
            badgeLayers.append(pill)
        }
    }

    private func index(at point: CGPoint) -> Int? {
        icons.firstIndex { $0.frame.insetBy(dx: -3, dy: -3).contains(point) }
    }

    override func mouseMoved(with event: NSEvent) {
        setHovered(index(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(nil)
    }

    private func setHovered(_ next: Int?) {
        guard next != hovered else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.1)
        if let hovered, icons.indices.contains(hovered) { icons[hovered].layer.transform = CATransform3DIdentity }
        if let next { icons[next].layer.transform = CATransform3DMakeScale(1.14, 1.14, 1) }
        CATransaction.commit()
        hovered = next

        guard let next, let frame = screenFrame(of: next) else {
            onHover?(nil)
            return
        }
        let entry = icons[next].entry
        onHover?(DockWatcher.Item(title: entry.title, bundleID: entry.bundleID, frame: frame, isFixedFrame: true))
    }

    #if DEBUG
    /// Ekran görüntüsü için: uygulamanın simgesi, imleç üstünde değilken.
    func item(bundleID: String) -> DockWatcher.Item? {
        guard let index = icons.firstIndex(where: { $0.entry.bundleID == bundleID }), let frame = screenFrame(of: index) else { return nil }
        return DockWatcher.Item(title: icons[index].entry.title, bundleID: bundleID, frame: frame, isFixedFrame: true)
    }

    /// Sınama: simgenin sağ tık menüsünü açar, 1,5 sn sonra kapatır.
    func testMenu(bundleID: String) {
        guard let index = icons.firstIndex(where: { $0.entry.bundleID == bundleID }), let menu = menuFor?(icons[index].entry) else { return }
        let timer = Timer(timeInterval: 1.5, repeats: false) { _ in MainActor.assumeIsolated { menu.cancelTracking() } }
        RunLoop.main.add(timer, forMode: .common)
        popUp(menu, besides: index)
    }
    #endif

    /// Önizleme simgenin yanına oturur; kare CGWindowList uzayında verilir.
    private func screenFrame(of index: Int) -> CGRect? {
        guard let window else { return nil }
        let onScreen = window.convertToScreen(convert(icons[index].frame, to: nil))
        return CGRect(x: onScreen.minX, y: primaryHeight - onScreen.maxY, width: onScreen.width, height: onScreen.height)
    }

    override func mouseDown(with event: NSEvent) {
        pressPoint = convert(event.locationInWindow, from: nil)
        pressed = index(at: pressPoint)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let index = index(at: convert(event.locationInWindow, from: nil)), let menu = menuFor?(icons[index].entry) else { return }
        setHovered(nil)
        popUp(menu, besides: index)
    }

    /// Menü simgenin yanında, Dock'un durduğu ekranın içinde açılır. Yer AppKit'e bırakılırsa
    /// (`popUpContextMenu`) ekranın alt kenarına sığmayan menü ekranın en üstüne gidebiliyor.
    private func popUp(_ menu: NSMenu, besides index: Int) {
        guard let window, let screen = window.screen else { return }
        let icon = window.convertToScreen(convert(icons[index].frame, to: nil))
        let bar = window.frame
        let size = menu.size
        let gap: CGFloat = 6
        let area = screen.frame.insetBy(dx: 8, dy: 8)
        var origin = vertical
            ? CGPoint(x: bar.midX < screen.frame.midX ? bar.maxX + gap : bar.minX - gap - size.width, y: icon.midY + size.height / 2)
            : CGPoint(x: icon.midX - size.width / 2, y: bar.maxY + gap + size.height)
        origin.x = max(area.minX, min(origin.x, area.maxX - size.width))
        origin.y = min(area.maxY, max(origin.y, area.minY + size.height))
        menu.popUp(positioning: nil, at: origin, in: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard onDrop != nil, let pressed, icons[pressed].entry.bundleID != nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        if !isDragging {
            guard hypot(point.x - pressPoint.x, point.y - pressPoint.y) > 6 else { return }
            isDragging = true
            setHovered(nil)
            badgeLayers.forEach { $0.isHidden = true }
            dropLine.backgroundColor = NSColor.controlAccentColor.cgColor
            dropLine.cornerRadius = 1.5
            layer?.addSublayer(dropLine)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let icon = icons[pressed]
        icon.layer.zPosition = 1
        icon.layer.opacity = isOutside(point) ? 0.35 : 0.8
        icon.layer.frame = icon.frame.offsetBy(dx: vertical ? 0 : point.x - pressPoint.x, dy: vertical ? point.y - pressPoint.y : 0)
        let slot = dropSlot(at: point)
        let edge: CGFloat
        if slot < icons.count { edge = (vertical ? icons[slot].frame.minY : icons[slot].frame.minX) - 4 }
        else { edge = (vertical ? icons[icons.count - 1].frame.maxY : icons[icons.count - 1].frame.maxX) + 1 }
        dropLine.isHidden = isOutside(point)
        dropLine.frame = vertical
            ? CGRect(x: icon.frame.minX, y: edge, width: icon.frame.width, height: 3)
            : CGRect(x: edge, y: icon.frame.minY, width: 3, height: icon.frame.height)
        CATransaction.commit()
    }

    /// Dock'tan belirgin biçimde uzağa sürüklendi.
    private func isOutside(_ point: CGPoint) -> Bool { !bounds.insetBy(dx: -50, dy: -50).contains(point) }

    /// Bırakılınca önüne gireceği simgenin sırası (`icons.count`: son).
    private func dropSlot(at point: CGPoint) -> Int {
        icons.firstIndex { (vertical ? $0.frame.midY : $0.frame.midX) > (vertical ? point.y : point.x) } ?? icons.count
    }

    private func finishDrag(at point: CGPoint) {
        isDragging = false
        dropLine.removeFromSuperlayer()
        guard let pressed, let id = icons[pressed].entry.bundleID else { return }
        // Yerine döner; sıra değiştiyse Dock yeniden kurulur.
        icons[pressed].layer.frame = icons[pressed].frame
        icons[pressed].layer.opacity = 1
        icons[pressed].layer.zPosition = 0
        badgeLayers.forEach { $0.isHidden = false }
        if isOutside(point) {
            onDropOutside?(id)
            return
        }
        let slot = dropSlot(at: point)
        guard slot != pressed, slot != pressed + 1 else { return }
        onDrop?(id, slot > 0 ? icons[slot - 1].entry.bundleID : nil, slot < icons.count ? icons[slot].entry.bundleID : nil)
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging {
            finishDrag(at: convert(event.locationInWindow, from: nil))
            pressed = nil
            return
        }
        let released = index(at: convert(event.locationInWindow, from: nil))
        defer { pressed = nil }
        guard let released, released == pressed, let frame = screenFrame(of: released) else { return }
        onChoose?(icons[released].entry, frame)
    }
}

/// Windows App tam ekrandayken macOS'un Dock'u ya da menü çubuğu (pencere başlığıyla) açılmasın diye
/// imleci o kenardan birkaç nokta içeride tutar. macOS tam ekranda ikisini imleç kenara değince
/// açıyor ve bunu başka bir uygulama için kapatmanın yolu yok (yalnızca uygulamanın kendi sunum
/// seçenekleri). Bedeli: Windows'ta aynı kenardaki görev çubuğu ya da kenara dayalı düğmeler
/// zorlaşır. Üst kenarda köşeler serbest: sıcak köşe çalışsın.
///
/// Musluk etkin (olayı değiştiriyor), bu yüzden her fare hareketi geri dönene kadar bekler. İlk
/// sürüm ana iş parçacığındaydı ve her olayda ekranları okuyordu; Windows App öndeyken imleç
/// gecikiyordu. Şimdi musluk kendi iş parçacığında, durum (ekranlar, tam ekran) ana iş
/// parçacığında uygulama ya da masaüstü değişince hesaplanır, Windows App önde değilken musluk kapalı.
@MainActor
final class FullScreenEdgeGuard {
    private let worker = EdgeGuardWorker()
    private var started = false
    private var observers: [NSObjectProtocol] = []
    private var guardsDock = false
    private var guardsTop = false

    private static let windowsAppID = "com.microsoft.rdc.macos"

    func configure(dock: Bool, menuBar: Bool) {
        guardsDock = dock
        guardsTop = menuBar
        if dock || menuBar {
            if !started {
                started = worker.start()
                installObservers()
            }
        } else if started {
            worker.stop()
            started = false
            observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
        }
        refresh()
    }

    private func installObservers() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSoon() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSoon() }
        })
    }

    /// Tam ekrana geçiş sürerken masaüstü listesi eski kalabiliyor: bir kez de biraz sonra bakılır.
    private func refreshSoon() {
        refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        guard started else { return }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.windowsAppID
        var config = EdgeGuardWorker.Config()
        if front, guardsDock || guardsTop {
            let screens = NSScreen.screens
            config.displays = screens.map { CGDisplayBounds($0.displayID) }
            config.fullScreen = screens.map { SceneSource.currentSpaceIsFullScreen(on: $0) }
            config.active = config.fullScreen.contains(true)
            config.guardsDock = guardsDock
            config.guardsTop = guardsTop
            config.edge = DockEdge(orientation: UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation"))
        }
        worker.config = config
    }
}

/// Musluk ve kenar hesabı kendi iş parçacığında; `config` ana iş parçacığından yazılır.
private final class EdgeGuardWorker: @unchecked Sendable {
    struct Config {
        var active = false
        var guardsDock = false
        var guardsTop = false
        var edge = DockEdge.bottom
        var displays: [CGRect] = []
        var fullScreen: [Bool] = []
    }

    /// Kenardan bu kadar nokta içeride tutulur. 2 yetmedi: imleç 1198'de (1200 yükseklik) dururken
    /// Dock yine açıldı (27.2).
    static let margin: CGFloat = 6

    private let lock = NSLock()
    private var _config = Config()
    var config: Config {
        get { lock.withLock { _config } }
        set {
            lock.withLock { _config = newValue }
            if let tap { CGEvent.tapEnable(tap: tap, enable: newValue.active) }
        }
    }

    private var runLoop: CFRunLoop?
    private var tap: CFMachPort?

    func start() -> Bool {
        let ready = DispatchSemaphore(value: 0)
        var ok = false
        let thread = Thread { [self] in
            ok = installTap()
            runLoop = CFRunLoopGetCurrent()
            ready.signal()
            if ok { CFRunLoopRun() }
        }
        thread.name = "berth.edge-guard"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return ok
    }

    func stop() {
        guard let runLoop else { return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { [self] in
            if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
            tap = nil
            CFRunLoopStop(CFRunLoopGetCurrent())
        }
        CFRunLoopWakeUp(runLoop)
        self.runLoop = nil
    }

    private func installTap() -> Bool {
        let mask = [CGEventType.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
            .reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let worker = Unmanaged<EdgeGuardWorker>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = worker.tap, worker.config.active { CGEvent.tapEnable(tap: tap, enable: true) }
            } else {
                worker.handle(event)
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: false)
        return true
    }

    private func handle(_ event: CGEvent) {
        let config = self.config
        guard config.active else { return }
        let point = event.location
        guard let index = config.displays.firstIndex(where: { $0.contains(point) }), config.fullScreen[index] else { return }
        let display = config.displays[index]
        if config.guardsTop, let target = MenuBarEdge.guarded(point, display: display, displays: config.displays, margin: Self.margin) {
            event.location = target
            if event.getIntegerValueField(.mouseEventDeltaY) < 0 { event.setIntegerValueField(.mouseEventDeltaY, value: 0) }
            return
        }
        guard config.guardsDock, let target = config.edge.guarded(point, display: display, displays: config.displays, margin: Self.margin) else { return }
        event.location = target
        // Kenara doğru itiş de Dock'u açabiliyor: o yöndeki hareket sıfırlanır.
        switch config.edge {
        case .bottom: if event.getIntegerValueField(.mouseEventDeltaY) > 0 { event.setIntegerValueField(.mouseEventDeltaY, value: 0) }
        case .left: if event.getIntegerValueField(.mouseEventDeltaX) < 0 { event.setIntegerValueField(.mouseEventDeltaX, value: 0) }
        case .right: if event.getIntegerValueField(.mouseEventDeltaX) > 0 { event.setIntegerValueField(.mouseEventDeltaX, value: 0) }
        }
    }
}
