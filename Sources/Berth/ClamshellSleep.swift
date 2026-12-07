import AppKit
import IOKit
import IOKit.ps
import OSLog
import ServiceManagement

/// `BerthSleepHelper` ile aynı olmalı (NSXPC seçici adlarıyla eşleşir).
@objc protocol SleepHelperProtocol {
    func setSleepDisabled(_ disabled: Bool, reply: @escaping (Bool) -> Void)
    /// Bu bağlantının tuttuğu uykuyu bırakır ve Mac'i hemen uyutur.
    func sleepNow(reply: @escaping (Bool) -> Void)
}

/// Pildeyken kapak kapalı ve harici monitör bağlıyken Mac'in uyumaması (isteğe bağlı).
///
/// macOS kapak kapalı çalışmaya (clamshell) yalnızca adaptör takılıyken izin veriyor; pildeyken kapak
/// kapanınca Mac uyuyor, monitör kararıyor. Herkese açık bir ayarı yok. Tek yol `pmset disablesleep`:
/// açıkken Mac hiç uyumaz, kapak kapanınca dahili ekran kapanır, harici monitör çalışır (MacBook Air
/// M2, 27.2 ile denendi). Bu yönetici yetkisi istediği için root olarak çalışan küçük bir yardımcıya
/// (`SMAppService.daemon`) bırakılır; kullanıcı bir kez Giriş Öğeleri'nde izin verir.
///
/// Uyku yalnızca gerektiğinde kapalı tutulur, aksi halde hemen geri açılır:
/// - harici monitör bağlıyken (çıkarılınca uyku açılır, çantadaki Mac uyanık kalmaz),
/// - adaptör takılı değilse pil %10'un üstündeyken,
/// - Berth açıkken (yardımcı, bağlantı koparsa kendisi açar; Berth çökse de).
/// İsteğe bağlı olarak monitör yokken de kapalı tutulur (kapak kapalıyken de, boşta kalınca da).
/// Ne olduğu sınanabilsin diye kapak, ekran, güç ve uyku olayları `sleep.log`'a yazılır.
///
/// Adaptör takılıyken de kapalı tutulur: kapak kapalıyken adaptör çekilince macOS hemen uyutuyor,
/// o anda yetişmek mümkün değil.
@MainActor
final class ClamshellSleep {
    enum HelperState: Equatable {
        case notRegistered, requiresApproval, enabled, unavailable
    }

    static let helperPlist = "io.github.brkhsdmr.berth.sleephelper.plist"
    private static let machService = "io.github.brkhsdmr.berth.sleephelper"
    static let minimumBattery = 10

    var onStateChange: ((HelperState, Bool) -> Void)?
    private(set) var helperState: HelperState = .notRegistered
    private(set) var isHolding = false

    private let log = Logger(subsystem: "io.github.brkhsdmr.berth", category: "ClamshellSleep")
    private let service = SMAppService.daemon(plistName: helperPlist)
    private var enabled = false
    private var withoutDisplay = false
    /// Monitörsüz kapak kapalı kalınca kaç dakika sonra uyutulsun (0: hiç).
    private var lidTimeout = 0
    private var lidClosedSince: Date?
    private var lidTimer: Timer?
    /// "Şimdi uyut"tan sonra, uyanana kadar uyku yeniden kapatılmaz.
    private var suspendedUntil: Date?
    private var lidNotify: IONotificationPortRef?
    private var lidObject: io_object_t = 0
    private var connection: NSXPCConnection?
    private var powerSource: CFRunLoopSource?
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    /// Açılışta bir kez, gerekmese de "uyku açık" gönderilir: önceden elle `disablesleep 1`
    /// yapılmışsa monitör yokken açık kalmasın.
    private var normalized = false

    func configure(enabled: Bool, withoutDisplay: Bool, lidTimeoutMinutes: Int) {
        if enabled != self.enabled || withoutDisplay != self.withoutDisplay || lidTimeoutMinutes != lidTimeout {
            SleepLog.write("Ayar: \(enabled ? "açık" : "kapalı"), monitörsüz: \(withoutDisplay ? "evet" : "hayır"), monitörsüz kapak süresi: \(lidTimeoutMinutes == 0 ? "yok" : "\(lidTimeoutMinutes) dk")")
        }
        self.enabled = enabled
        self.withoutDisplay = withoutDisplay
        self.lidTimeout = lidTimeoutMinutes
        if enabled {
            register()
            start()
        } else {
            stop()
        }
        evaluate()
    }

    /// Berth kapanırken: uyku geri açılır (yanıt beklenir, yardımcı da bağlantı kopunca açardı).
    func shutdown() {
        enabled = false
        if isHolding, let proxy = connection?.synchronousRemoteObjectProxyWithErrorHandler({ _ in }) as? SleepHelperProtocol {
            proxy.setSleepDisabled(false) { _ in }
        }
        isHolding = false
        connection?.invalidate()
        connection = nil
        stop()
    }

    /// Uyku kapalıyken Apple menüsündeki Uyu çalışmıyor; Berth menüsünden ya da süre dolunca bu kullanılır.
    func sleepNow(reason: String) {
        SleepLog.write("Uyutuluyor: \(reason) (\(Self.situation()))")
        suspendedUntil = Date().addingTimeInterval(90)
        lidClosedSince = nil
        lidTimer?.invalidate()
        lidTimer = nil
        guard helperState == .enabled || service.status == .enabled else {
            Self.fallbackSleep()
            return
        }
        let connection = self.connection ?? makeConnection()
        let proxy = connection.remoteObjectProxyWithErrorHandler { error in
            DispatchQueue.main.async {
                SleepLog.write("Yardımcıya ulaşılamadı, pmset sleepnow deneniyor: \(error.localizedDescription)")
                ClamshellSleep.fallbackSleep()
            }
        } as? SleepHelperProtocol
        proxy?.sleepNow { [weak self] ok in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.isHolding = false
                    if !ok {
                        SleepLog.write("Yardımcı uyutamadı, pmset sleepnow deneniyor")
                        ClamshellSleep.fallbackSleep()
                    }
                }
            }
        }
    }

    /// Uyku açıksa (kimse tutmuyorsa) kullanıcı yetkisiyle de uyutulabilir.
    nonisolated static func fallbackSleep() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["sleepnow"]
        try? process.run()
    }

    /// İzin verilmediyse Sistem Ayarları > Giriş Öğeleri açılır.
    func openApproval() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func refreshHelperState() {
        switch service.status {
        case .enabled: helperState = .enabled
        case .requiresApproval: helperState = .requiresApproval
        case .notRegistered: helperState = .notRegistered
        case .notFound: helperState = .unavailable
        @unknown default: helperState = .unavailable
        }
        onStateChange?(helperState, isHolding)
    }

    private func register() {
        if service.status == .notRegistered || service.status == .notFound {
            do {
                try service.register()
            } catch {
                log.error("Uyku yardımcısı kaydedilemedi: \(String(describing: error), privacy: .public)")
            }
        }
        refreshHelperState()
    }

    private func start() {
        guard observers.isEmpty else { return }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                SleepLog.write("Uyandı (\(Self.situation()))")
                self?.suspendedUntil = nil
                self?.lidClosedSince = nil
                self?.evaluate()
            }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                SleepLog.write("UYKUYA GİRİYOR (\(Self.situation()), Berth tutuyor: \(self?.isHolding == true ? "evet" : "hayır"))")
            }
        })
        for (name, text) in [(NSWorkspace.screensDidSleepNotification, "Ekranlar kapandı"), (NSWorkspace.screensDidWakeNotification, "Ekranlar açıldı")] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { SleepLog.write("\(text) (\(Self.situation()))") }
            })
        }
        startLidWatch()
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let guardian = Unmanaged<ClamshellSleep>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { guardian.evaluate() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            powerSource = source
        }
        // İzin sonradan verilebilir, monitör bildirimi kaçabilir: dakikada bir de bakılır.
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshHelperState()
                self?.evaluate()
            }
        }
    }

    private func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers.removeAll()
        if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .commonModes) }
        powerSource = nil
        timer?.invalidate()
        timer = nil
        if lidObject != 0 { IOObjectRelease(lidObject); lidObject = 0 }
        if let lidNotify { IONotificationPortDestroy(lidNotify) }
        lidNotify = nil
    }

    /// Kapak açılıp kapanınca IOPMrootDomain `kIOPMMessageClamshellStateChange` gönderir.
    private func startLidWatch() {
        guard lidNotify == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { IONotificationPortDestroy(port); return }
        defer { IOObjectRelease(root) }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let result = IOServiceAddInterestNotification(port, root, kIOGeneralInterest, { context, _, message, _ in
            // kIOPMMessageClamshellStateChange = iokit_family_msg(sub_iokit_powermanagement, 0x100)
            guard message == 0xE003_4100, let context else { return }
            let guardian = Unmanaged<ClamshellSleep>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                SleepLog.write("Kapak \(ClamshellSleep.lidClosed() ? "kapandı" : "açıldı") (\(ClamshellSleep.situation()))")
                guardian.evaluate()
            }
        }, context, &lidObject)
        guard result == KERN_SUCCESS else { IONotificationPortDestroy(port); return }
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
        lidNotify = port
    }

    private func evaluate() {
        let display = Self.externalDisplayConnected()
        if let until = suspendedUntil, until < Date() { suspendedUntil = nil }
        let want = enabled && suspendedUntil == nil && (withoutDisplay || display) && Self.powerAllows()
        checkLidTimeout(display: display)
        if want != isHolding || (want && connection == nil) || (enabled && !normalized) { send(want) }
    }

    /// Monitörsüz kapak kapalı kalma süresi: çantadaki Mac uyanık kalmasın (isteğe bağlı).
    private func checkLidTimeout(display: Bool) {
        guard enabled, withoutDisplay, lidTimeout > 0, suspendedUntil == nil, !display, Self.lidClosed() else {
            lidClosedSince = nil
            lidTimer?.invalidate()
            lidTimer = nil
            return
        }
        let since = lidClosedSince ?? Date()
        if lidClosedSince == nil {
            lidClosedSince = since
            SleepLog.write("Monitörsüz kapak kapalı: \(lidTimeout) dk sonra uyutulacak")
        }
        let remaining = since.addingTimeInterval(TimeInterval(lidTimeout * 60)).timeIntervalSinceNow
        if remaining <= 0 {
            sleepNow(reason: "monitörsüz kapak \(lidTimeout) dk kapalı kaldı")
            return
        }
        if lidTimer == nil {
            lidTimer = Timer.scheduledTimer(withTimeInterval: remaining + 1, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.lidTimer = nil
                    self?.evaluate()
                }
            }
        }
    }

    private func send(_ disabled: Bool) {
        if !disabled, connection == nil, normalized {
            isHolding = false
            onStateChange?(helperState, isHolding)
            return
        }
        guard helperState == .enabled || service.status == .enabled else {
            refreshHelperState()
            return
        }
        normalized = true
        let connection = self.connection ?? makeConnection()
        let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self] error in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.log.error("Uyku yardımcısına ulaşılamadı: \(String(describing: error), privacy: .public)")
                    SleepLog.write("Yardımcıya ulaşılamadı: \(error.localizedDescription)")
                    self?.connection?.invalidate()
                    self?.connection = nil
                    self?.isHolding = false
                    self?.refreshHelperState()
                }
            }
        } as? SleepHelperProtocol
        proxy?.setSleepDisabled(disabled) { [weak self] ok in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isHolding = disabled && ok
                    SleepLog.write("Uyku \(disabled ? "KAPATILDI" : "açıldı")\(ok ? "" : " (BAŞARISIZ)") (\(Self.situation()))")
                    self.log.notice("Uyku \(disabled ? "kapatıldı" : "açıldı", privacy: .public) (başarılı: \(ok))")
                    self.onStateChange?(self.helperState, self.isHolding)
                }
            }
        }
    }

    private func makeConnection() -> NSXPCConnection {
        let connection = NSXPCConnection(machServiceName: Self.machService, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: SleepHelperProtocol.self)
        connection.invalidationHandler = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.connection = nil; self?.isHolding = false } }
        }
        connection.resume()
        self.connection = connection
        return connection
    }

    /// Dahili ekran dışında çevrim içi bir ekran var mı (kapak kapalıyken dahili ekran listede olmaz).
    static func externalDisplayConnected() -> Bool {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return false }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return false }
        return displays.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
    }

    static func lidClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool ?? false
    }

    /// Günlük satırları için: kapak, monitör, güç.
    static func situation() -> String {
        var power = "adaptör"
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for source in list {
                guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                      d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
                let percent = (d[kIOPSCurrentCapacityKey] as? Int ?? 0) * 100 / max(d[kIOPSMaxCapacityKey] as? Int ?? 100, 1)
                power = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue ? "adaptör %\(percent)" : "pil %\(percent)"
            }
        }
        return "kapak \(lidClosed() ? "kapalı" : "açık"), monitör \(externalDisplayConnected() ? "var" : "yok"), \(power)"
    }

    /// Adaptör takılıysa ya da pil eşiğin üstündeyse.
    static func powerAllows() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return true }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            if description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue { return true }
            let current = description[kIOPSCurrentCapacityKey] as? Int ?? 100
            let maximum = description[kIOPSMaxCapacityKey] as? Int ?? 100
            return maximum > 0 && current * 100 / maximum > minimumBattery
        }
        return true
    }
}

/// `~/Library/Logs/Berth/sleep.log`: release derlemede de yazılır, kapak/uyku davranışı zamanla sınansın diye.
/// 1 MB'ı geçince eski yarısı atılır.
enum SleepLog {
    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Berth/sleep.log")
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static func write(_ line: String) {
        let text = "\(formatter.string(from: Date())) \(line)\n"
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            if let size = try? handle.seekToEnd(), size > 1_000_000,
               let data = try? Data(contentsOf: url) {
                try? data.suffix(500_000).write(to: url)
                try? handle.seek(toOffset: 0)
                _ = try? handle.seekToEnd()
            }
            handle.write(Data(text.utf8))
        } else {
            try? Data(text.utf8).write(to: url)
        }
    }
}
