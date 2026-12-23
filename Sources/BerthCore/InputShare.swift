import Foundation

/// Mac'in klavye ve faresini ağdaki bir Windows bilgisayarla paylaşma: kurallar ve ileti biçimi.
///
/// İmleç Mac ekranının seçilen kenarından itilince denetim Windows'a geçer; Mac olayları yutar ve
/// şifreli bağlantıdan gönderir, Windows `SendInput` ile basar. Windows'ta imleç karşı kenara
/// dayanınca denetim Mac'e döner. Panolar iki yönde eşitlenir.
///
/// İletiler: ilk bayt tür, alanlar küçük sonlu (little-endian). Her ileti şifreli bir çerçevedir.
public enum ShareMessage: Equatable, Sendable {
    // Mac → Windows
    /// Denetim Windows'a geçti. `edge`: imlecin belirdiği kenar ve o kenar boyunca konumu (0…1);
    /// nil ise imleç Windows'ta olduğu yerde kalır (kısayolla ya da Mac'ten geçiş).
    case enter(edge: ShareEdge?, position: Float)
    /// Denetim Mac'e döndü: basılı her şey bırakılsın.
    case leave
    case move(dx: Int16, dy: Int16)
    case button(ShareButton, down: Bool)
    /// Windows tekerlek birimi (bir çentik 120).
    case wheel(dy: Int16, dx: Int16)
    /// Windows tarama kodu (set 1).
    case key(scan: UInt16, extended: Bool, down: Bool)
    case accepted
    case blocked
    // İki yön
    case clipboard(String)
    case ping
    // Windows → Mac
    case hello(name: String)
    /// Windows'ta Shift basılıyken imleç bir kenara itildi; konum kenar boyunca 0…1. Mac yönlendirir
    /// (alt: Mac, yan: öbür Windows) ya da yok sayar; Windows denetimi `leave` gelene kadar bırakmaz.
    case exit(edge: ShareEdge, position: Float)

    public func encoded() -> Data {
        var data = Data()
        func u8(_ v: UInt8) { data.append(v) }
        func i16(_ v: Int16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func f32(_ v: Float) { withUnsafeBytes(of: v.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        switch self {
        case .enter(let edge, let position): u8(0x45); u8(edge?.rawValue ?? 0xFF); f32(position)
        case .leave: u8(0x4C)
        case .move(let dx, let dy): u8(0x4D); i16(dx); i16(dy)
        case .button(let b, let down): u8(0x42); u8(b.rawValue); u8(down ? 1 : 0)
        case .wheel(let dy, let dx): u8(0x57); i16(dy); i16(dx)
        case .key(let scan, let extended, let down): u8(0x4B); u16(scan); u8((extended ? 1 : 0) | (down ? 0 : 2))
        case .accepted: u8(0x4F)
        case .blocked: u8(0x5A)
        case .clipboard(let text): u8(0x43); data.append(Data(text.utf8))
        case .ping: u8(0x50)
        case .hello(let name): u8(0x48); data.append(Data(name.utf8))
        case .exit(let edge, let position): u8(0x58); u8(edge.rawValue); f32(position)
        }
        return data
    }

    public init?(decoding data: Data) {
        let bytes = [UInt8](data)
        guard let type = bytes.first else { return nil }
        func i16(_ at: Int) -> Int16? { at + 2 <= bytes.count ? Int16(bitPattern: UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8) : nil }
        func u16(_ at: Int) -> UInt16? { i16(at).map { UInt16(bitPattern: $0) } }
        func f32(_ at: Int) -> Float? {
            guard at + 4 <= bytes.count else { return nil }
            let bits = UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
            return Float(bitPattern: bits)
        }
        func text() -> String { String(decoding: bytes.dropFirst(), as: UTF8.self) }
        switch type {
        case 0x45:
            guard bytes.count >= 6, let position = f32(2) else { return nil }
            self = .enter(edge: ShareEdge(rawValue: bytes[1]), position: position)
        case 0x4C: self = .leave
        case 0x4D:
            guard let dx = i16(1), let dy = i16(3) else { return nil }
            self = .move(dx: dx, dy: dy)
        case 0x42:
            guard bytes.count >= 3, let b = ShareButton(rawValue: bytes[1]) else { return nil }
            self = .button(b, down: bytes[2] != 0)
        case 0x57:
            guard let dy = i16(1), let dx = i16(3) else { return nil }
            self = .wheel(dy: dy, dx: dx)
        case 0x4B:
            guard let scan = u16(1), bytes.count >= 4 else { return nil }
            self = .key(scan: scan, extended: bytes[3] & 1 != 0, down: bytes[3] & 2 == 0)
        case 0x4F: self = .accepted
        case 0x5A: self = .blocked
        case 0x43: self = .clipboard(text())
        case 0x50: self = .ping
        case 0x48: self = .hello(name: text())
        case 0x58:
            guard bytes.count >= 6, let edge = ShareEdge(rawValue: bytes[1]), let position = f32(2) else { return nil }
            self = .exit(edge: edge, position: position)
        default: return nil
        }
    }
}

public enum ShareEdge: UInt8, Sendable, CaseIterable {
    case left = 0, right = 1, top = 2, bottom = 3

    public var opposite: ShareEdge {
        switch self {
        case .left: return .right
        case .right: return .left
        case .top: return .bottom
        case .bottom: return .top
        }
    }
}

/// Monitörde yan yana duran Windows'lar arasında yönlendirme: Windows'tan gelen `exit` nereye gider.
public enum ShareRoute: Equatable, Sendable {
    /// İmleç Mac'te bu kenardan girer (hareket yönünün karşısı).
    case mac(entering: ShareEdge)
    case computer(String, entering: ShareEdge)

    /// `sides`: bilgisayar adı → monitördeki yeri (sol/sağ). Alt kenar ve dış yan kenar Mac'e döner;
    /// iç yan kenar o yöndeki komşuya geçer. Gidecek yer yoksa nil.
    public static func route(from name: String, edge: ShareEdge, sides: [String: ShareEdge]) -> ShareRoute? {
        if edge == .bottom { return .mac(entering: .top) }
        guard let side = sides[name], edge == .left || edge == .right else { return nil }
        if edge == side { return .mac(entering: edge.opposite) } // Dış kenar (soldakinin solu, sağdakinin sağı) Mac'e döner.
        guard let neighbour = sides.first(where: { $0.key != name && $0.value == edge })?.key else { return nil }
        return .computer(neighbour, entering: edge.opposite)
    }
}

public enum ShareButton: UInt8, Sendable {
    case left = 0, right = 1, middle = 2, back = 3, forward = 4
}

/// Bilgisayarlar arası geçiş kısayolları: ⌃⌥ + rakam (1 Mac, 2… Windows'lar).
public enum ShareHotKeys {
    /// Rakam tuşlarının macOS sanal tuş kodları, 1…9.
    public static let digitKeyCodes: [Int] = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    /// Tuş kodu ve niteleyicilerden yuva (1…9). Mac klavyesinde ⌃⌥, eşlemesi kalkmış Windows
    /// klavyesinde Ctrl+Alt de ⌃⌥ gelir; eşlemeli Windows klavyesinde Ctrl+Alt ⌘⌃ olarak gelir.
    public static func slot(keyCode: Int, control: Bool, option: Bool, command: Bool, shift: Bool) -> Int? {
        guard !shift, control, option != command, let index = digitKeyCodes.firstIndex(of: keyCode) else { return nil }
        return index + 1
    }
}

/// macOS sanal tuş kodundan Windows tarama koduna (set 1). Konum eşlemesi: karakteri Windows'un
/// kendi klavye dizilimi üretir, iki tarafta aynı dizilim (ör. Türkçe Q) seçili olmalı.
///
/// Niteleyiciler macOS'un eşlemesinden sonra gelir: ⌃ → Ctrl, ⌥ → Alt, ⌘ → Windows tuşu. Windows
/// klavyesinin eşlemesi paylaşım sırasında kaldırıldığı için onun tuşları kendi adıyla gider; dahili
/// klavyede Berth'in "Windows'a yakın" eşlemesiyle boşluğun yanındaki tuş Ctrl olur. fn gönderilmez.
public enum ShareKeyMap {
    public struct Scan: Equatable, Sendable {
        public let code: UInt16
        public let extended: Bool
        public init(_ code: UInt16, extended: Bool = false) {
            self.code = code
            self.extended = extended
        }
    }

    /// `iso`: ISO klavyede Apple, 1'in solundaki tuşla sol Shift'in sağındaki tuşun kodlarını değiştirir.
    public static func scan(forKeyCode keyCode: Int, iso: Bool) -> Scan? {
        if keyCode == 10 { return Scan(iso ? 0x29 : 0x56) }
        if keyCode == 50 { return Scan(iso ? 0x56 : 0x29) }
        return table[keyCode]
    }

    private static let table: [Int: Scan] = {
        var t: [Int: Scan] = [:]
        let plain: [(Int, UInt16)] = [
            (0, 0x1E), (1, 0x1F), (2, 0x20), (3, 0x21), (4, 0x23), (5, 0x22), (6, 0x2C), (7, 0x2D), (8, 0x2E), (9, 0x2F),
            (11, 0x30), (12, 0x10), (13, 0x11), (14, 0x12), (15, 0x13), (16, 0x15), (17, 0x14), (18, 0x02), (19, 0x03),
            (20, 0x04), (21, 0x05), (22, 0x07), (23, 0x06), (24, 0x0D), (25, 0x0A), (26, 0x08), (27, 0x0C), (28, 0x09),
            (29, 0x0B), (30, 0x1B), (31, 0x18), (32, 0x16), (33, 0x1A), (34, 0x17), (35, 0x19), (36, 0x1C), (37, 0x26),
            (38, 0x24), (39, 0x28), (40, 0x25), (41, 0x27), (42, 0x2B), (43, 0x33), (44, 0x35), (45, 0x31), (46, 0x32),
            (47, 0x34), (48, 0x0F), (49, 0x39), (51, 0x0E), (53, 0x01), (56, 0x2A), (57, 0x3A), (58, 0x38), (59, 0x1D),
            (60, 0x36), (64, 0x68), (65, 0x53), (67, 0x37), (69, 0x4E), (71, 0x45), (78, 0x4A), (79, 0x69), (80, 0x6A),
            (81, 0x59), (82, 0x52), (83, 0x4F), (84, 0x50), (85, 0x51), (86, 0x4B), (87, 0x4C), (88, 0x4D), (89, 0x47),
            (90, 0x6B), (91, 0x48), (92, 0x49), (96, 0x3F), (97, 0x40), (98, 0x41), (99, 0x3D), (100, 0x42), (101, 0x43),
            (103, 0x57), (105, 0x64), (106, 0x67), (107, 0x65), (109, 0x44), (111, 0x58), (113, 0x66), (118, 0x3E),
            (120, 0x3C), (122, 0x3B),
        ]
        for (k, s) in plain { t[k] = Scan(s) }
        let extended: [(Int, UInt16)] = [
            (54, 0x5C), (55, 0x5B), (61, 0x38), (62, 0x1D), (75, 0x35), (76, 0x1C), (110, 0x5D), (114, 0x52), (115, 0x47),
            (116, 0x49), (117, 0x53), (119, 0x4F), (121, 0x51), (123, 0x4B), (124, 0x4D), (125, 0x50), (126, 0x48),
        ]
        for (k, s) in extended { t[k] = Scan(s, extended: true) }
        return t
    }()

    /// Niteleyici tuş kodu ve aygıta bağlı bayrak biti (`CGEventFlags` alt bitleri): basılı mı.
    public static let modifierMasks: [Int: UInt64] = [
        59: 0x01, 56: 0x02, 60: 0x04, 55: 0x08, 54: 0x10, 58: 0x20, 61: 0x40, 62: 0x2000,
    ]
}

/// Kenara "itme": imleç kenardayken o yöndeki hareket kısa sürede eşiği aşarsa geçilir. Kenara
/// yaslanan Dock simgelerine giderken yanlışlıkla geçilmesin diye anlık dokunuş yetmez.
public struct EdgePressure: Sendable {
    public var threshold: Double
    public var window: TimeInterval
    private var pushed = 0.0
    private var started: TimeInterval?

    public init(threshold: Double = 60, window: TimeInterval = 0.35) {
        self.threshold = threshold
        self.window = window
    }

    /// `outward`: kenar yönündeki hareket (pozitif = dışa). Geçilmeliyse true ve sıfırlanır.
    public mutating func feed(atEdge: Bool, outward: Double, time: TimeInterval) -> Bool {
        guard atEdge, outward > 0 else {
            if !atEdge || outward < 0 { reset() }
            return false
        }
        if let started, time - started > window { reset() }
        if started == nil { started = time }
        pushed += outward
        if pushed >= threshold {
            reset()
            return true
        }
        return false
    }

    public mutating func reset() {
        pushed = 0
        started = nil
    }
}

/// Tekerlek: macOS piksel kaydırmasını Windows tekerlek birimine çevirir (40 piksel = bir satır,
/// üç satır = 120). Kesirler birikir, küçük trackpad hareketleri kaybolmaz.
public struct WheelAccumulator: Sendable {
    private var restY = 0.0
    private var restX = 0.0
    public static let unitsPerPixel = 3.0

    public init() {}

    /// macOS'ta pozitif dy yukarı kaydırma (içerik aşağı iner), Windows'ta da öyle; yatayda işaret ters.
    public mutating func feed(pixelsY: Double, pixelsX: Double) -> (dy: Int16, dx: Int16) {
        restY += pixelsY * Self.unitsPerPixel
        restX += -pixelsX * Self.unitsPerPixel
        let y = restY.rounded(.towardZero), x = restX.rounded(.towardZero)
        restY -= y
        restX -= x
        return (Int16(clamping: Int(y)), Int16(clamping: Int(x)))
    }
}
