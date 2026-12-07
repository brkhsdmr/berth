import Foundation
import IOKit.pwr_mgt
import Security

/// Berth'ün uyku yardımcısı: root olarak launchd ile çalışır (`SMAppService.daemon`) ve tek bir iş
/// yapar: `pmset -a disablesleep` değerini açar ya da kapatır. Pildeyken kapak kapalı ve harici
/// monitör bağlıyken macOS'un Mac'i uyutmaması için gerekiyor (macOS bunu yalnızca adaptörle izin
/// veriyor, değiştirmek yönetici yetkisi ister).
///
/// - Yalnızca aynı geliştirici imzasını taşıyan Berth bağlanabilir (bağlantı imza koşulu).
/// - Uykuyu kapatan bağlantı koparsa (Berth kapandı ya da çöktü) uyku hemen geri açılır: Mac uyanık
///   kalıp çantada ısınmasın.
/// - Bağlantı kalmayınca yardımcı bir süre sonra çıkar; launchd gerektiğinde yeniden başlatır.

/// Berth'teki `SleepHelperProtocol` ile aynı olmalı (NSXPC seçici adlarıyla eşleşir).
@objc protocol SleepHelperProtocol {
    func setSleepDisabled(_ disabled: Bool, reply: @escaping (Bool) -> Void)
    /// Bu bağlantının tuttuğu uykuyu bırakır ve Mac'i hemen uyutur.
    func sleepNow(reply: @escaping (Bool) -> Void)
}

final class Helper: NSObject, NSXPCListenerDelegate, SleepHelperProtocol {
    private let queue = DispatchQueue(label: "berth.sleephelper")
    private var holders = 0
    private var connections = 0

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: SleepHelperProtocol.self)
        let session = Session(helper: self)
        connection.exportedObject = session
        connection.invalidationHandler = { [weak self] in self?.ended(session) }
        connection.interruptionHandler = { [weak self] in self?.ended(session) }
        queue.sync { connections += 1 }
        connection.resume()
        return true
    }

    func setSleepDisabled(_ disabled: Bool, reply: @escaping (Bool) -> Void) { reply(false) }
    func sleepNow(reply: @escaping (Bool) -> Void) { reply(false) }

    /// "Şimdi uyut": uyku kapalıyken Apple menüsündeki Uyu reddediliyor, bu yüzden önce açılır.
    fileprivate func sleepNow(_ session: Session) -> Bool {
        _ = update(session, disabled: false)
        let port = IOPMFindPowerManagement(kIOMainPortDefault)
        guard port != 0 else { return false }
        defer { IOServiceClose(port) }
        return IOPMSleepSystem(port) == kIOReturnSuccess
    }

    fileprivate func update(_ session: Session, disabled: Bool) -> Bool {
        queue.sync {
            if disabled != session.holds {
                session.holds = disabled
                holders += disabled ? 1 : -1
            }
            return Self.pmset(holders > 0)
        }
    }

    private func ended(_ session: Session) {
        queue.sync {
            if session.holds {
                session.holds = false
                holders -= 1
                if holders == 0 { _ = Self.pmset(false) }
            }
            guard !session.ended else { return }
            session.ended = true
            connections -= 1
            if connections == 0 {
                queue.asyncAfter(deadline: .now() + 30) { [weak self] in
                    if self?.connections == 0 { exit(0) }
                }
            }
        }
    }

    private static func pmset(_ disabled: Bool) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-a", "disablesleep", disabled ? "1" : "0"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    /// Kendi imzamızdaki takım kimliği; Berth de aynı kimlikle imzalı olmalı.
    static func clientRequirement() -> String {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        if SecCodeCopySelf([], &code) == errSecSuccess, let code,
           SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
           SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
           let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String {
            return "identifier \"io.github.brkhsdmr.berth\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        }
        return "identifier \"io.github.brkhsdmr.berth\""
    }
}

/// Bir bağlantının durumu: uykuyu o mu kapattı.
final class Session: NSObject, SleepHelperProtocol {
    private weak var helper: Helper?
    var holds = false
    var ended = false
    init(helper: Helper) { self.helper = helper }

    func setSleepDisabled(_ disabled: Bool, reply: @escaping (Bool) -> Void) {
        reply(helper?.update(self, disabled: disabled) ?? false)
    }

    func sleepNow(reply: @escaping (Bool) -> Void) {
        reply(helper?.sleepNow(self) ?? false)
    }
}

let helper = Helper()
let listener = NSXPCListener(machServiceName: "io.github.brkhsdmr.berth.sleephelper")
listener.setConnectionCodeSigningRequirement(Helper.clientRequirement())
listener.delegate = helper
listener.resume()
RunLoop.main.run()
