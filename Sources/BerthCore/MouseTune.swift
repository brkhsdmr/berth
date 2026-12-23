import Foundation

/// Harici farede hız ve ivmenin ayrı ayarlanması: Windows'taki "İşaretçi hassasiyetini artır"
/// hissine yaklaşmak için.
///
/// macOS'un "İzleme hızı" kaydırıcısı ikisini tek değere bağlar: hızı artırmak eğriyi de dikleştirir
/// (kısa harekette durgun, hızlıda fırlayan imleç). Burada iki ayrı değer var:
/// - hız: temel çarpan. Fare olduğundan düşük DPI'lı gibi gösterilerek uygulanır
///   (`HIDPointerResolution` = 400 / hız DPI). Kısa mesafeyi belirler.
/// - ivme: macOS ivme eğrisi (`HIDMouseAcceleration`, sistem kaydırıcısıyla aynı ölçek: 0 düz,
///   3 sistemin en diki). Uzun ve hızlı hareketi belirler.
///
/// Değerler `hidutil property --matching … --set …` ile yalnız seçilen farenin servisine yazılır;
/// izin istemez, kalıcı değildir.
///
/// macOS 27'de Bluetooth LE fareler (DriverKit sürücüsü, `AppleUserHIDEventService`) yazılan
/// çözünürlüğü yok sayıyor: ivme filtresi çözünürlüğü sürücünün kendi özelliğinden okuyor. Çarpan
/// (`HIDPointerAccelerationMultiplier`) ve kullanıcı eğrileri (`HIDUserPointerAccelCurves`) de
/// bu farelerde etkisiz kaldı (Logi M240 ile denendi). İşleyen tek yol düz ölçek: ivme eğrisi kapanır,
/// hareket hız kadar büyütülür (`HIDUseLinearScalingMouseAcceleration`). Berth artık bütün farelerde
/// ivmesiz düz ölçek yazıyor; hız tek değer, 1–20 kademe (`MouseProfile.windowsStep`).
public enum MouseTune {
    public static let speedRange: ClosedRange<Double> = 0.5...4.0
    /// Sistem kaydırıcısı 3'te biter; üstü de kabul ediliyor, uzun mesafe için pay bırakıldı.
    public static let accelerationRange: ClosedRange<Double> = 0...5
    /// Berth'ün önerisi: Windows'ta EPP açık, hız 20/20 hissine yakın (HP Z3700 ile denendi).
    public static let defaultSpeed = 2.0
    public static let defaultAcceleration = 3.0

    /// macOS'un harici farelere varsaydığı çözünürlük.
    public static let defaultDPI = 400.0

    public static func clampSpeed(_ value: Double) -> Double { min(speedRange.upperBound, max(speedRange.lowerBound, value)) }
    public static func clampAcceleration(_ value: Double) -> Double {
        min(accelerationRange.upperBound, max(accelerationRange.lowerBound, value))
    }

    /// 16.16 sabit noktalı değer.
    public static func fixed(_ value: Double) -> Int { Int((value * 65536).rounded()) }

    /// Hız çarpanının `HIDPointerResolution` karşılığı (16.16, DPI).
    public static func resolution(forSpeed speed: Double) -> Int { fixed(defaultDPI / clampSpeed(speed)) }

    public static func propertiesJSON(speed: Double, acceleration: Double) -> String {
        propertiesJSON(resolution: resolution(forSpeed: speed), acceleration: fixed(clampAcceleration(acceleration)))
    }

    /// macOS'un kendi değerleri: varsayılan çözünürlük ve Sistem Ayarları'ndaki izleme hızı.
    public static func systemPropertiesJSON(scaling: Double) -> String {
        propertiesJSON(resolution: fixed(defaultDPI), acceleration: fixed(scaling))
    }

    public static let steps = 1...20
    /// En yüksek kademenin (20) düz ölçeği. 1× HP Z3700 ile yavaş bulundu (2026-12-23).
    public static let maxFlatScale = 3.0
    /// Hız kademesinin düz ölçeği: kademe / 20 × en yüksek ölçek.
    public static func flatScale(forStep step: Int) -> Double {
        Double(min(max(step, steps.lowerBound), steps.upperBound)) / 20 * maxFlatScale
    }

    /// İvmesiz düz ölçek (sınırlama olmadan; kademeler için).
    public static func flatScaleJSON(_ scale: Double) -> String {
        "{\"HIDUseLinearScalingMouseAcceleration\":1,\"HIDMouseAcceleration\":\(fixed(scale))}"
    }

    /// Çözünürlüğü yok sayan fareler için düz ölçek: imleç hareketi `speed` kadar büyür, ivme yok.
    public static func flatPropertiesJSON(speed: Double) -> String {
        "{\"HIDUseLinearScalingMouseAcceleration\":1,\"HIDMouseAcceleration\":\(fixed(clampSpeed(speed)))}"
    }

    /// Düz ölçek kapalı yazılır: önceden düz ölçekte kaldıysa macOS'un eğrisi geri gelsin.
    static func propertiesJSON(resolution: Int, acceleration: Int) -> String {
        "{\"HIDUseLinearScalingMouseAcceleration\":0,\"HIDPointerResolution\":\(resolution),\"HIDMouseAcceleration\":\(acceleration)}"
    }

    /// Fare ürün adıyla eşlenir: bazı fareler (HP Z3700) üretici ve ürün kimliğini ters bildiriyor.
    public static func matchingJSON(mouseName: String) -> String {
        let escaped = mouseName.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "{\"Product\":\"\(escaped)\",\"PrimaryUsagePage\":1,\"PrimaryUsage\":2}"
    }
}

/// Bir farenin ayarı. Fareler ürün adıyla ayrı saklanır.
public struct MouseProfile: Equatable, Sendable {
    /// Kapalıyken fare macOS'un kendi ayarıyla çalışır.
    public var enabled: Bool
    public var speed: Double
    public var acceleration: Double
    /// Hız kademesi (1–20, Windows'taki kaydırıcı gibi); ivme yok. 20 = `MouseTune.maxFlatScale`,
    /// alt kademeler orantılı. Hız ve ivme alanları
    /// eski sürümden kalır, kullanılmaz.
    public var windowsStep: Int = 20
    public var flatScale: Double { MouseTune.flatScale(forStep: windowsStep) }

    public init(enabled: Bool = true, speed: Double = MouseTune.defaultSpeed, acceleration: Double = MouseTune.defaultAcceleration) {
        self.enabled = enabled
        self.speed = MouseTune.clampSpeed(speed)
        self.acceleration = MouseTune.clampAcceleration(acceleration)
    }

    /// Berth'ün önerdiği değerler.
    public static let suggested = MouseProfile()

    /// macOS'un bu fareye kendi uyguladığının karşılığı: temel hız ve Sistem Ayarları'ndaki
    /// izleme hızı (`com.apple.mouse.scaling`) ivme olarak.
    public static func system(scaling: Double) -> MouseProfile {
        MouseProfile(speed: 1, acceleration: scaling)
    }

    /// `UserDefaults` için.
    public var dictionary: [String: Any] { ["enabled": enabled, "speed": speed, "acceleration": acceleration, "windowsStep": windowsStep] }

    public init(dictionary: [String: Any]) {
        self.init(enabled: dictionary["enabled"] as? Bool ?? true,
                  speed: (dictionary["speed"] as? NSNumber)?.doubleValue ?? MouseTune.defaultSpeed,
                  acceleration: (dictionary["acceleration"] as? NSNumber)?.doubleValue ?? MouseTune.defaultAcceleration)
        windowsStep = min(20, max(1, (dictionary["windowsStep"] as? NSNumber)?.intValue ?? 20))
    }
}
