import AppKit
import BerthCore

/// Tek başına basılıp bırakılan değiştirici tuşla (ör. sağ Option) işlem tetikler.
///
/// Yalnızca dinleyen bir olay musluğu (Erişilebilirlik izni yeter): olayları değiştirmez,
/// geciktirmez. Değiştirici değişimleri, tuş ve fare basışları izlenir; arada başka bir şey olursa
/// (ör. sağ Option ile karakter yazmak) tetiklenmez.
@MainActor
final class SoloKeyTrigger {
    var action: (() -> Void)?
    /// `false` dönerse tetiklenmez (ör. Windows App öndeyken).
    var isAllowed: (() -> Bool)?

    private var detector = SoloModifierDetector(key: .off)
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    func configure(key: SoloModifierKey) {
        detector = SoloModifierDetector(key: key)
        if key == .off { stop() } else { start() }
    }

    private func start() {
        guard tap == nil else { return }
        let types: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let trigger = Unmanaged<SoloKeyTrigger>.fromOpaque(context).takeUnretainedValue()
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            let flags = event.flags.rawValue
            MainActor.assumeIsolated { trigger.handle(type: type, keyCode: keyCode, flags: flags) }
            return Unmanaged.passUnretained(event)
        }, userInfo: context) else { return }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
    }

    private func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    private func handle(type: CGEventType, keyCode: UInt16, flags: UInt64) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .flagsChanged:
            if detector.flagsChanged(keyCode: keyCode, flags: flags, time: ProcessInfo.processInfo.systemUptime),
               isAllowed?() ?? true {
                action?()
            }
        default:
            detector.interrupted()
        }
    }
}
