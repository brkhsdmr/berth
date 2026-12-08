import Foundation

/// Tek başına basılıp bırakılan bir değiştirici tuş (ör. sağ Option) ile işlem tetikleme.
public enum SoloModifierKey: String, CaseIterable, Sendable {
    case off, rightOption, rightCommand, rightControl, rightShift

    /// macOS sanal tuş kodu (`kVK_Right…`).
    public var keyCode: UInt16? {
        switch self {
        case .off: return nil
        case .rightOption: return 61
        case .rightCommand: return 54
        case .rightControl: return 62
        case .rightShift: return 60
        }
    }

    /// `CGEventFlags` içindeki aygıta bağlı bit (NX_DEVICER…KEYMASK).
    public var deviceMask: UInt64 {
        switch self {
        case .off: return 0
        case .rightOption: return 0x40
        case .rightCommand: return 0x10
        case .rightControl: return 0x2000
        case .rightShift: return 0x04
        }
    }

    public var label: String {
        switch self {
        case .off: return tx("Kapalı", "Off")
        case .rightOption: return tx("Sağ ⌥ Option", "Right ⌥ Option")
        case .rightCommand: return tx("Sağ ⌘ Command", "Right ⌘ Command")
        case .rightControl: return tx("Sağ ⌃ Control", "Right ⌃ Control")
        case .rightShift: return tx("Sağ ⇧ Shift", "Right ⇧ Shift")
        }
    }

    /// Sol ve sağ tüm değiştiricilerin aygıt bitleri.
    public static let allDeviceMasks: UInt64 = 0x01 | 0x02 | 0x04 | 0x08 | 0x10 | 0x20 | 0x40 | 0x2000
}

/// Tuş tek başına ve kısa basılıp bırakıldı mı: arada başka tuş, tık ya da değiştirici varsa sayılmaz
/// (ör. sağ Option ile özel karakter yazmak tetiklemez).
public struct SoloModifierDetector: Sendable {
    public let key: SoloModifierKey
    public var maximumHold: TimeInterval = 0.5
    private var pressedAt: TimeInterval?

    public init(key: SoloModifierKey) { self.key = key }

    /// Değiştirici değişimi; dönen değer `true` ise işlem tetiklenmeli.
    public mutating func flagsChanged(keyCode: UInt16, flags: UInt64, time: TimeInterval) -> Bool {
        guard let target = key.keyCode else { return false }
        guard keyCode == target else {
            pressedAt = nil
            return false
        }
        if flags & key.deviceMask != 0 {
            let others = flags & SoloModifierKey.allDeviceMasks & ~key.deviceMask
            pressedAt = others == 0 ? time : nil
            return false
        }
        defer { pressedAt = nil }
        guard let pressedAt else { return false }
        return time - pressedAt <= maximumHold
    }

    /// Tuş basılı iken başka bir tuşa ya da fareye basıldı.
    public mutating func interrupted() { pressedAt = nil }
}
