import AppKit
import BerthCore
import Carbon.HIToolbox
import Network

/// Mac'in klavye ve faresini ağdaki Windows bilgisayarlarla paylaşır (Windows'taki Berth bağlanır).
///
/// Düzen: Windows'lar monitörde yan yana (sol / sağ, ayardan), Mac kendi ekranında.
/// - Geçiş: ⌃⌥1 Mac, ⌃⌥2 soldaki, ⌃⌥3 sağdaki Windows. Mac'te Shift basılıyken imleci sol ya da sağ
///   kenara itmek o yandaki Windows'a geçirir. Windows'ta Shift basılıyken alt kenar Mac'e, yan kenar
///   öbür Windows'a geçirir (`ShareRoute`). Esc'e bir saniyede üç kez basmak da Mac'e döndürür.
/// - Windows'tayken etkin bir olay musluğu klavye, tık, hareket ve kaydırmayı yutup gönderir; Mac'teki
///   imleç yerinde sabitlenip gizlenir. Harici klavyelerin niteleme eşlemesi bu sürede kalkar.
/// - Pano (düz metin) bağlı tüm bilgisayarlarla eşitlenir.
///
/// Geçmeyenler: üç/dört parmak hareketleri, ses ve parlaklık tuşları (Mac'te kalır), ⌘Tab gibi
/// sistemin olay musluğundan önce aldığı kısayollar.
@MainActor
final class InputShare {
    enum State: Equatable { case off, waiting, connected([String]), remote(String, [String]) }

    var onStateChange: ((State) -> Void)?
    /// Denetim Windows'a geçerken/dönerken (harici klavye eşlemesi için).
    var onRemoteChange: ((Bool) -> Void)?
    /// Bilgisayarların monitördeki yeri; yeni bağlanana yer vermek için `assignSide` çağrılır.
    var sides: (() -> [String: ShareEdge])?
    var assignSide: ((String) -> Void)?

    private(set) var state: State = .off { didSet { if state != oldValue { onStateChange?(state) } } }
    private var enabled = false
    private var clipboardSync = true

    private var links: [String: ShareLink] = [:]
    /// Denetimin bulunduğu bilgisayar; nil ise Mac.
    private var active: String?

    private var watchTap: CFMachPort?
    private var watchSource: CFRunLoopSource?
    /// Windows'tayken olayları yakalayan musluk; kendi iş parçacığında.
    private let relay = CaptureRelay()
    private var capturing = false
    private var pressure = EdgePressure(threshold: 24, window: 0.4)
    private var frozen = CGPoint.zero
    private var cursorHidden = false
    private var hotKeys: [GlobalHotKey] = []

    private var clipboardTimer: Timer?
    private var lastChangeCount = NSPasteboard.general.changeCount
    private var lastReceived: String?
    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willSleepNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.returnToMac() }
            })
        }
        observers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.returnToMac() }
        })
    }

    func configure(enabled: Bool, clipboard: Bool) {
        self.enabled = enabled
        clipboardSync = clipboard
        if !enabled {
            returnToMac()
            links.values.forEach { $0.close() }
            links = [:]
        }
        updateHotKeys()
        updateWatching()
        updateClipboardTimer()
        refreshState()
    }

    /// Kod yenilenince ya da bir bilgisayarın bağlantısı kesilince.
    func disconnect(named name: String? = nil) {
        for (key, link) in links where name == nil || key.caseInsensitiveCompare(name!) == .orderedSame { link.close() }
    }

    // MARK: Bağlantılar (köprünün kuyruğundan)

    nonisolated func accept(_ connection: NWConnection, line: String, buffer: Data, token: String, blocked: Set<String>, queue: DispatchQueue) {
        guard let link = ShareLink(connection: connection, line: line, token: token, blocked: blocked, queue: queue) else {
            connection.cancel()
            return
        }
        link.onReady = { [weak self] link in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.attach(link) } }
        }
        link.onMessage = { [weak self] link, message in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.received(message, from: link) } }
        }
        link.onClose = { [weak self] link in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.detach(link) } }
        }
        link.start(buffer: buffer)
    }

    private func attach(_ link: ShareLink) {
        guard enabled else { link.close(); return }
        if let old = links[link.name], old !== link {
            if active == link.name { returnToMac() }
            old.close()
        }
        links[link.name] = link
        assignSide?(link.name)
        DockTrace.log("paylasim: \(link.name) baglandi")
        if links.count == 1 { lastChangeCount = NSPasteboard.general.changeCount }
        updateWatching()
        updateClipboardTimer()
        refreshState()
    }

    private func detach(_ link: ShareLink) {
        guard links[link.name] === link else { return }
        DockTrace.log("paylasim: \(link.name) koptu")
        if active == link.name { returnToMac() }
        links[link.name] = nil
        updateWatching()
        updateClipboardTimer()
        refreshState()
    }

    private func received(_ message: ShareMessage, from link: ShareLink) {
        guard links[link.name] === link else { return }
        switch message {
        case .exit(let edge, let position):
            guard active == link.name else { return }
            switch ShareRoute.route(from: link.name, edge: edge, sides: sides?() ?? [:]) {
            case .mac(let entering): returnToMac(entering: entering, position: position)
            case .computer(let name, let entering): go(to: name, entering: entering, position: position)
            case nil: break
            }
        case .clipboard(let text):
            applyClipboard(text)
            for (name, other) in links where name != link.name { other.send(.clipboard(text)) }
        default: break
        }
    }

    private func refreshState() {
        guard enabled else { state = .off; return }
        let names = links.keys.sorted()
        guard !names.isEmpty else { state = .waiting; return }
        state = active.map { .remote($0, names) } ?? .connected(names)
    }

    private func computer(at side: ShareEdge) -> String? {
        let map = sides?() ?? [:]
        return links.keys.sorted().first { map[$0] == side }
    }

    // MARK: Kısayollar

    private func updateHotKeys() {
        hotKeys = []
        guard enabled else { return }
        // ⌃⌥ ve (eşlemeli Windows klavyesinde Ctrl+Alt'ın geldiği) ⌘⌃.
        for (index, keyCode) in ShareHotKeys.digitKeyCodes.prefix(3).enumerated() {
            for (offset, modifiers) in [controlKey | optionKey, cmdKey | controlKey].enumerated() {
                let slot = index + 1
                if let hotKey = GlobalHotKey(keyCode: UInt32(keyCode), modifiers: UInt32(modifiers), id: UInt32(210 + index * 2 + offset), action: { [weak self] in
                    MainActor.assumeIsolated { self?.slotPressed(slot) }
                }) {
                    hotKeys.append(hotKey)
                }
            }
        }
    }

    private func slotPressed(_ slot: Int) {
        switch slot {
        case 1: returnToMac()
        case 2: if let name = computer(at: .left) { go(to: name, entering: nil, position: 0.5) }
        case 3: if let name = computer(at: .right) { go(to: name, entering: nil, position: 0.5) }
        default: break
        }
    }

    // MARK: Shift + kenar (Mac'teyken)

    private func updateWatching() {
        let want = enabled && !links.isEmpty && !capturing
        if want, watchTap == nil {
            let types: [CGEventType] = [.mouseMoved]
            watchTap = makeTap(types: types, options: .listenOnly, place: .tailAppendEventTap) { share, type, event in
                share.watch(type: type, event: event)
                return true
            }
            watchSource = watchTap.map { addSource($0) }
        } else if !want, let tap = watchTap {
            removeTap(tap, source: watchSource)
            watchTap = nil
            watchSource = nil
            pressure.reset()
        }
    }

    private func watch(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let watchTap { CGEvent.tapEnable(tap: watchTap, enable: true) }
            return
        }
        let flags = event.flags.intersection([.maskShift, .maskControl, .maskAlternate, .maskCommand])
        guard flags == .maskShift else { pressure.reset(); return }
        let location = event.location
        let dx = Double(event.getIntegerValueField(.mouseEventDeltaX))
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        let bounds = ids.map { CGDisplayBounds($0) }
        guard let minX = bounds.map(\.minX).min(), let maxX = bounds.map(\.maxX).max() else { return }
        let side: ShareEdge? = location.x <= minX + 1 && dx < 0 ? .left : location.x >= maxX - 2 && dx > 0 ? .right : nil
        guard let side else { pressure.reset(); return }
        if pressure.feed(atEdge: true, outward: abs(dx), time: ProcessInfo.processInfo.systemUptime),
           let name = computer(at: side) {
            // Sola giden imleç soldaki bilgisayarın sağ kenarından, aynı yükseklikte girer (ve tersi).
            let screen = bounds.first { $0.minY <= location.y && location.y < $0.maxY } ?? bounds[0]
            let y = Float((location.y - screen.minY) / max(screen.height, 1))
            go(to: name, entering: side.opposite, position: y)
        }
    }

    // MARK: Geçiş

    private func go(to name: String, entering edge: ShareEdge?, position: Float) {
        guard let link = links[name], active != name else { return }
        if let previous = active { links[previous]?.send(.leave) }
        if !capturing {
            // İmleç olduğu yerde sabitlenir ve gizlenir; hareket olaylarda gelmeye devam eder.
            frozen = CGEvent(source: nil)?.location ?? .zero
            relay.onSlot = { [weak self] slot in MainActor.assumeIsolated { self?.slotPressed(slot) } }
            relay.onEscape = { [weak self] in MainActor.assumeIsolated { self?.returnToMac() } }
            guard relay.start(link: link, frozen: frozen) else {
                DockTrace.log("paylasim: yakalama muslugu kurulamadi (Erisilebilirlik izni?)")
                return
            }
            capturing = true
            updateWatching()
            CGEventSource(stateID: .combinedSessionState)?.localEventsSuppressionInterval = 0
            CGAssociateMouseAndMouseCursorPosition(0)
            hideCursor()
            onRemoteChange?(true)
        } else {
            relay.retarget(link)
        }
        active = name
        link.send(.enter(edge: edge, position: position))
        DockTrace.log("paylasim: denetim \(name) bilgisayarinda")
        refreshState()
    }

    /// `entering`: imlecin Mac ekranlarına girdiği kenar ve o kenar boyunca konumu; nil ise imleç
    /// Mac'te bırakıldığı yere döner (kısayol, Esc).
    private func returnToMac(entering edge: ShareEdge? = nil, position: Float = 0.5) {
        guard capturing else { return }
        relay.stop()
        capturing = false
        CGAssociateMouseAndMouseCursorPosition(1)
        CGWarpMouseCursorPosition(edge.map { Self.point(entering: $0, position: CGFloat(position)) } ?? frozen)
        showCursor()
        if let previous = active { links[previous]?.send(.leave) }
        active = nil
        onRemoteChange?(false)
        pressure.reset()
        DockTrace.log("paylasim: denetim Mac'te")
        updateWatching()
        refreshState()
    }

    /// Mac ekranlarının birleşiminde kenarın biraz içi (CG: sol üst orijin).
    private static func point(entering edge: ShareEdge, position: CGFloat) -> CGPoint {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        let all = ids.map { CGDisplayBounds($0) }
        let area = all.dropFirst().reduce(all.first ?? CGDisplayBounds(CGMainDisplayID())) { $0.union($1) }
        let t = min(max(position, 0), 1)
        switch edge {
        case .left: return CGPoint(x: area.minX + 3, y: area.minY + t * (area.height - 1))
        case .right: return CGPoint(x: area.maxX - 4, y: area.minY + t * (area.height - 1))
        case .top: return CGPoint(x: area.minX + t * (area.width - 1), y: area.minY + 3)
        case .bottom: return CGPoint(x: area.minX + t * (area.width - 1), y: area.maxY - 4)
        }
    }

    // MARK: İmleç

    /// Arka plandaki uygulama imleci gizleyebilsin diye belgesiz bağlantı özelliği (yoksa imleç
    /// görünür kalır, yerinde sabit durur).
    private func hideCursor() {
        typealias Connection = @convention(c) () -> Int32
        typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let anywhere = UnsafeMutableRawPointer(bitPattern: -2)
        if let c = dlsym(anywhere, "_CGSDefaultConnection") ?? dlsym(anywhere, "CGSMainConnectionID"),
           let p = dlsym(anywhere, "CGSSetConnectionProperty") {
            let connection = unsafeBitCast(c, to: Connection.self)()
            let result = unsafeBitCast(p, to: SetProperty.self)(connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
            DockTrace.log("paylasim: imlec gizleme ozelligi \(result)")
        }
        if !cursorHidden, CGDisplayHideCursor(CGMainDisplayID()) == .success { cursorHidden = true }
    }

    private func showCursor() {
        if cursorHidden { CGDisplayShowCursor(CGMainDisplayID()) }
        cursorHidden = false
    }

    // MARK: Pano

    private func updateClipboardTimer() {
        let want = enabled && clipboardSync && !links.isEmpty
        if want, clipboardTimer == nil {
            clipboardTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkClipboard() }
            }
        } else if !want {
            clipboardTimer?.invalidate()
            clipboardTimer = nil
        }
    }

    private func checkClipboard() {
        let board = NSPasteboard.general
        guard board.changeCount != lastChangeCount else { return }
        lastChangeCount = board.changeCount
        // Dosya kopyalandıysa panoda adı da düz metin olarak durur; onu göndermek Windows'ta RDP'nin
        // koyduğu dosya kaydını silip yapıştırmayı bozuyordu. Dosyalı panoya dokunulmaz.
        let types = board.types ?? []
        guard !types.contains(.fileURL), !types.contains(NSPasteboard.PasteboardType("NSFilenamesPboardType")) else { return }
        guard let text = board.string(forType: .string), text != lastReceived, text.utf8.count <= 1_000_000 else { return }
        lastReceived = nil
        links.values.forEach { $0.send(.clipboard(text)) }
    }

    private func applyClipboard(_ text: String) {
        guard clipboardSync, text.utf8.count <= 1_000_000 else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        lastReceived = text
        lastChangeCount = board.changeCount
    }

    // MARK: Musluk yardımcıları

    private typealias Handler = (InputShare, CGEventType, CGEvent) -> Bool

    private final class Box {
        weak var share: InputShare?
        let handler: Handler
        init(_ share: InputShare, _ handler: @escaping Handler) {
            self.share = share
            self.handler = handler
        }
    }
    private var boxes: [CFMachPort: Box] = [:]

    private func makeTap(types: [CGEventType], options: CGEventTapOptions, place: CGEventTapPlacement, handler: @escaping Handler) -> CFMachPort? {
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let box = Box(self, handler)
        let pointer = Unmanaged.passRetained(box).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: place, options: options, eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let box = Unmanaged<Box>.fromOpaque(context).takeUnretainedValue()
            let keep = MainActor.assumeIsolated { () -> Bool in
                guard let share = box.share else { return true }
                return box.handler(share, type, event)
            }
            return keep ? Unmanaged.passUnretained(event) : nil
        }, userInfo: pointer) else {
            Unmanaged<Box>.fromOpaque(pointer).release()
            return nil
        }
        boxes[tap] = box
        return tap
    }

    private func addSource(_ tap: CFMachPort) -> CFRunLoopSource {
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)!
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return source
    }

    private func removeTap(_ tap: CFMachPort, source: CFRunLoopSource?) {
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        CFMachPortInvalidate(tap)
        if let box = boxes.removeValue(forKey: tap) { Unmanaged.passUnretained(box).release() }
    }
}

/// Windows'tayken klavye, tık, hareket ve kaydırmayı yakalayıp etkin bağlantıya gönderen musluk.
///
/// Kendi iş parçacığında ve run loop'unda çalışır: ana iş parçacığı o an meşgulse (zamanlayıcı,
/// ayarlar penceresi) hareket beklemesin. Bağlantıya gönderme `ShareLink`'in kuyruğunda; geçiş
/// kısayolu ve Esc ana iş parçacığına bildirilir.
final class CaptureRelay: @unchecked Sendable {
    var onSlot: (@Sendable (Int) -> Void)?
    var onEscape: (@Sendable () -> Void)?

    private let lock = NSLock()
    private var link: ShareLink?
    private var frozen = CGPoint.zero
    private var wheel = WheelAccumulator()
    private var swallowedKeyUps: Set<Int> = []
    private var escapes: [TimeInterval] = []
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?

    /// Musluğu kurar; kurulamazsa (izin yoksa) false.
    func start(link: ShareLink, frozen: CGPoint) -> Bool {
        lock.lock()
        self.link = link
        self.frozen = frozen
        wheel = WheelAccumulator()
        swallowedKeyUps = []
        escapes = []
        lock.unlock()
        let ready = DispatchSemaphore(value: 0)
        var created = false
        let thread = Thread { [self] in
            let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                        .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged,
                                        .otherMouseDragged, .scrollWheel, .keyDown, .keyUp, .flagsChanged]
            let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
            guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let relay = Unmanaged<CaptureRelay>.fromOpaque(context).takeUnretainedValue()
                return relay.handle(type: type, event: event) ? Unmanaged.passUnretained(event) : nil
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
                ready.signal()
                return
            }
            let source = CFMachPortCreateRunLoopSource(nil, port, 0)
            let loop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(loop, source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            lock.lock()
            tap = port
            runLoop = loop
            lock.unlock()
            created = true
            ready.signal()
            CFRunLoopRun()
            CFRunLoopRemoveSource(loop, source, .commonModes)
            CFMachPortInvalidate(port)
        }
        thread.name = "Berth paylaşım"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return created
    }

    func retarget(_ link: ShareLink) {
        lock.lock()
        self.link = link
        swallowedKeyUps = []
        lock.unlock()
    }

    func stop() {
        lock.lock()
        let port = tap, loop = runLoop
        tap = nil
        runLoop = nil
        link = nil
        lock.unlock()
        if let port { CGEvent.tapEnable(tap: port, enable: false) }
        if let loop { CFRunLoopStop(loop) }
    }

    /// `false`: olay yutulur (Mac'e geçmez).
    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return true
        default: break
        }
        guard let link else { return true }
        switch type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            let dx = Int(event.getIntegerValueField(.mouseEventDeltaX)), dy = Int(event.getIntegerValueField(.mouseEventDeltaY))
            if dx != 0 || dy != 0 { link.sendMove(dx: dx, dy: dy) }
            // Fareden ayırma her zaman tutmuyor: imleç kaydıysa yerine geri alınır.
            let location = event.location
            if abs(location.x - frozen.x) > 0.5 || abs(location.y - frozen.y) > 0.5 { CGWarpMouseCursorPosition(frozen) }
        case .leftMouseDown, .leftMouseUp:
            link.send(.button(.left, down: type == .leftMouseDown))
        case .rightMouseDown, .rightMouseUp:
            link.send(.button(.right, down: type == .rightMouseDown))
        case .otherMouseDown, .otherMouseUp:
            let number = event.getIntegerValueField(.mouseEventButtonNumber)
            let button: ShareButton = number == 3 ? .back : number == 4 ? .forward : .middle
            link.send(.button(button, down: type == .otherMouseDown))
        case .scrollWheel:
            let continuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
            let y = continuous ? event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1) : Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1)) * 40
            let x = continuous ? event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2) : Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2)) * 40
            let units = wheel.feed(pixelsY: y, pixelsX: x)
            if units.dy != 0 || units.dx != 0 { link.send(.wheel(dy: units.dy, dx: units.dx)) }
        case .keyDown, .keyUp:
            let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            if type == .keyUp, swallowedKeyUps.remove(keyCode) != nil { return false }
            if type == .keyDown {
                let flags = event.flags
                let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                if let slot = ShareHotKeys.slot(keyCode: keyCode, control: flags.contains(.maskControl), option: flags.contains(.maskAlternate),
                                                command: flags.contains(.maskCommand), shift: flags.contains(.maskShift)) {
                    swallowedKeyUps.insert(keyCode)
                    if !repeated, let onSlot { DispatchQueue.main.async { onSlot(slot) } }
                    return false
                }
                if keyCode == kVK_Escape, !repeated {
                    let now = ProcessInfo.processInfo.systemUptime
                    escapes = escapes.filter { now - $0 < 1 } + [now]
                    if escapes.count >= 3 {
                        escapes = []
                        if let onEscape { DispatchQueue.main.async { onEscape() } }
                        return false
                    }
                }
            }
            sendKey(keyCode: keyCode, down: type == .keyDown, event: event, to: link)
        case .flagsChanged:
            let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            if keyCode == kVK_CapsLock {
                sendKey(keyCode: keyCode, down: true, event: event, to: link)
                sendKey(keyCode: keyCode, down: false, event: event, to: link)
            } else if let mask = ShareKeyMap.modifierMasks[keyCode] {
                sendKey(keyCode: keyCode, down: event.flags.rawValue & mask != 0, event: event, to: link)
            }
        default: break
        }
        return false
    }

    private func sendKey(keyCode: Int, down: Bool, event: CGEvent, to link: ShareLink) {
        let keyboardType = UInt32(event.getIntegerValueField(.keyboardEventKeyboardType))
        let iso = KBGetLayoutType(Int16(truncatingIfNeeded: keyboardType)) == kKeyboardISO
        guard let scan = ShareKeyMap.scan(forKeyCode: keyCode, iso: iso) else { return }
        link.send(.key(scan: scan.code, extended: scan.extended, down: down))
    }
}
