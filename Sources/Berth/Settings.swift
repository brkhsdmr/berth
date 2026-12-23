import AppKit
import Carbon.HIToolbox
import BerthCore
import ServiceManagement
import SwiftUI
import SystemConfiguration

// MARK: - Model

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var display: String

    /// V1 ⌥Space'i kullandığı sürece çakışmasın diye varsayılan ⌥⇧Space.
    static let standard = Shortcut(keyCode: UInt32(kVK_Space), carbonModifiers: UInt32(optionKey | shiftKey), display: "⌥⇧Space")
    /// Yan yana iki pencerenin yerini değiştirir.
    static let swapStandard = Shortcut(keyCode: UInt32(kVK_Space), carbonModifiers: UInt32(controlKey | optionKey), display: "⌃⌥Space")
}

@MainActor
final class AppSettings: ObservableObject {
    private enum Key {
        static let dockPreviews = "dockPreviewsEnabled"
        static let shortcut = "shortcut"
        static let swapShortcut = "swapShortcut"
        static let swapShortcutEnabled = "swapShortcutEnabled"
        static let swapSoloKey = "swapSoloKey"
        static let swapWholeRegion = "swapWholeRegion"
        static let cycleSoloKey = "cycleSoloKey"
        static let cycleSameAppOnly = "cycleSameAppOnly"
        static let splitHandle = "splitHandleEnabled"
        static let splitHandlePosition = "splitHandlePosition"
        static let splitHandleLine = "splitHandleLineVisible"
        static let regionMenu = "regionMenuEnabled"
        static let regionPalette = "regionPaletteEnabled"
        static let regionPaletteHover = "regionPaletteHover"
        static let regionDock = "regionDockEnabled"
        static let fullScreenDock = "fullScreenDockEnabled"
        static let fullScreenDockInWindowsApp = "fullScreenDockInWindowsApp"
        static let fullScreenMenuBarInWindowsApp = "fullScreenMenuBarInWindowsApp"
        static let clamshellSleep = "clamshellSleepEnabled"
        static let clamshellWithoutDisplay = "clamshellSleepWithoutDisplay"
        static let clamshellLidTimeout = "clamshellLidTimeoutMinutes"
        static let keepDockOpen = "keepDockOpenDuringPreview"
        static let berthDock = "berthDockEnabled"
        static let berthDockScreens = "berthDockScreens"
        static let berthDockHidesSystem = "berthDockHidesSystem"
        static let sceneCurrentDisplayOnly = "sceneCurrentDisplayOnly"
        static let windowPreviews = "windowPreviewsEnabled"
        static let otherAppsScroll = "otherAppsScrollEnabled"
        static let trackpadGesture = "trackpadGestureEnabled"
        // Tek seçenekli eski sürüm: sahneyi açan parmak sayısı. Açılışta `trackpadGestures`'a taşınır.
        static let trackpadFingers = "trackpadFingers"
        static let trackpadGestures = "trackpadGestures"
        static let hotCorner = "hotCorner"
        static let hotCornerDelay = "hotCornerDelay"
        static let shortcutEnabled = "shortcutEnabled"
        static let remoteBridge = "remoteBridgeEnabled"
        static let remoteToken = "remoteToken"
        static let inputShare = "inputShareEnabled"
        static let inputShareSides = "inputShareSides"
        static let inputShareClipboard = "inputShareClipboard"
        static let remoteSessions = "remoteSessionNames"
        static let blockedRemotes = "remoteBlockedNames"
        static let sessionAliases = "remoteSessionAliases"
        static let mouseTune = "mouseTuneEnabled"
        static let mouseProfiles = "mouseProfiles"
        static let edgeSwitch = "edgeSwitchEnabled"
        static let remoteKeyboardLift = "remoteKeyboardLift"
        static let edgeSwitchBand = "edgeSwitchBand"
        static let edgeSwitchHold = "edgeSwitchHoldKeys"
        static let scrollWheel = "scrollWheelLinesEnabled"
        static let scrollLines = "scrollWheelLines"
        // Tek fareli ilk sürüm; açılışta `mouseProfiles`'a taşınır.
        static let mouseName = "mouseTuneName"
        static let mouseSpeed = "mouseTuneSpeed"
        static let mouseAcceleration = "mouseTuneAcceleration"
    }

    @Published var dockPreviewsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(dockPreviewsEnabled, forKey: Key.dockPreviews)
            onDockPreviewsChange?(dockPreviewsEnabled)
        }
    }

    /// Kapalıyken hiç ekran yakalaması yapılmaz ve Ekran Kaydı izni istenmez.
    @Published var windowPreviewsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(windowPreviewsEnabled, forKey: Key.windowPreviews)
            onWindowPreviewsChange?(windowPreviewsEnabled)
        }
    }

    /// Sahnede aşağı kaydırınca sabit olmayan uygulamaların pencereleri kendi hücrelerinde görünür.
    @Published var otherAppsScrollEnabled: Bool {
        didSet { UserDefaults.standard.set(otherAppsScrollEnabled, forKey: Key.otherAppsScroll) }
    }

    /// 3 ve 4 parmakla dikey kaydırmanın işleri (`TrackpadGestureTap`).
    @Published private(set) var trackpadGestures: TrackpadGestureMap
    /// macOS'un o anki trackpad hareketi ayarı (kaydedilmez).
    @Published private(set) var systemGestures = SystemTrackpad.gestures

    /// Bir hücreyi değiştirir ve macOS'un ayarını tabloya en yakın hâle getirir.
    func setGesture(_ action: GestureAction, fingers: Int, direction: SwipeDirection) {
        var next = trackpadGestures
        next[fingers, direction] = action
        trackpadGestures = next
        UserDefaults.standard.set(next.dictionary, forKey: Key.trackpadGestures)
        let equivalent = next.systemEquivalent
        if equivalent != systemGestures { SystemTrackpad.write(equivalent) }
        refreshSystemGestures()
    }

    /// Sistem Ayarları değişmiş olabilir.
    func refreshSystemGestures() {
        let current = SystemTrackpad.gestures
        if current != systemGestures { systemGestures = current }
        onTrackpadGesturesChange?()
    }

    @Published var hotCorner: ScreenCorner {
        didSet {
            UserDefaults.standard.set(hotCorner.rawValue, forKey: Key.hotCorner)
            onHotCornerChange?(hotCorner, hotCornerDelay)
        }
    }

    /// Köşede bu kadar beklenince tetiklenir; kazara değmeleri eler.
    @Published var hotCornerDelay: Double {
        didSet {
            UserDefaults.standard.set(hotCornerDelay, forKey: Key.hotCornerDelay)
            onHotCornerChange?(hotCorner, hotCornerDelay)
        }
    }

    @Published var shortcutEnabled: Bool {
        didSet {
            UserDefaults.standard.set(shortcutEnabled, forKey: Key.shortcutEnabled)
            onShortcutEnabledChange?(shortcutEnabled)
        }
    }

    /// Bu adları taşıyan Windows App oturumlarında hareket Windows'taki sahneye iletilir.
    @Published var remoteSessionNames: String {
        didSet { UserDefaults.standard.set(remoteSessionNames, forKey: Key.remoteSessions) }
    }

    /// Windows'taki uygulamanın bu Mac'e bağlanmasına izin verilir (`RemoteBridge`).
    @Published var remoteBridgeEnabled: Bool {
        didSet {
            UserDefaults.standard.set(remoteBridgeEnabled, forKey: Key.remoteBridge)
            onRemoteBridgeChange?(remoteBridgeEnabled)
        }
    }

    /// Windows'ta girilen eşleştirme kodu.
    @Published private(set) var remoteToken: String
    /// Şu an bağlı Windows bilgisayarları (kaydedilmez).
    @Published var connectedRemotes: [String] = []
    /// Klavye ve fareyi ağdaki Windows ile paylaşma (`InputShare`).
    @Published var inputShareEnabled: Bool {
        didSet { UserDefaults.standard.set(inputShareEnabled, forKey: Key.inputShare); onInputShareChange?() }
    }
    /// Bilgisayar adı → monitördeki yeri ("left" / "right").
    @Published var inputShareSides: [String: String] {
        didSet { UserDefaults.standard.set(inputShareSides, forKey: Key.inputShareSides) }
    }
    var inputShareSideMap: [String: ShareEdge] {
        inputShareSides.compactMapValues { $0 == "left" ? .left : $0 == "right" ? .right : nil }
    }
    /// Yeni bağlanan bilgisayara boş yeri verir (ilk sol, sonra sağ).
    func assignInputShareSide(_ name: String) {
        guard inputShareSides[name] == nil else { return }
        let used = Set(inputShareSides.values)
        inputShareSides[name] = used.contains("left") ? (used.contains("right") ? "right" : "right") : "left"
    }
    func inputShareSide(for name: String) -> Binding<String> {
        Binding(get: { self.inputShareSides[name] ?? "left" }, set: { side in
            var sides = self.inputShareSides
            // Aynı yerdeki öbür bilgisayar karşı yana geçer.
            for (other, value) in sides where other != name && value == side { sides[other] = side == "left" ? "right" : "left" }
            sides[name] = side
            self.inputShareSides = sides
        })
    }
    @Published var inputShareClipboard: Bool {
        didSet { UserDefaults.standard.set(inputShareClipboard, forKey: Key.inputShareClipboard); onInputShareChange?() }
    }
    /// Arayüzde gösterilen paylaşım durumu.
    @Published var inputShareState: InputShare.State = .off
    var onInputShareChange: (() -> Void)?

    /// Bilgisayar adı (küçük harf) → Windows App'teki oturum adı. Oturum başlığı bilgisayarın
    /// Windows adını taşımıyorsa hareketin hangi bilgisayara gideceği buradan bulunur.
    @Published var remoteSessionAliases: [String: String] {
        didSet { UserDefaults.standard.set(remoteSessionAliases, forKey: Key.sessionAliases) }
    }

    func sessionAlias(for computer: String) -> Binding<String> {
        Binding(
            get: { self.remoteSessionAliases[computer.lowercased()] ?? "" },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespaces)
                self.remoteSessionAliases[computer.lowercased()] = trimmed.isEmpty ? nil : trimmed
            })
    }

    /// Bağlantısı ayarlardan kesilen Windows bilgisayarları; izin verilene kadar bağlanamaz.
    @Published private(set) var blockedRemotes: [String]

    func disconnectRemote(_ name: String) {
        guard !blockedRemotes.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return }
        setBlockedRemotes(blockedRemotes + [name])
    }

    func allowRemote(_ name: String) {
        setBlockedRemotes(blockedRemotes.filter { $0.caseInsensitiveCompare(name) != .orderedSame })
    }

    private func setBlockedRemotes(_ names: [String]) {
        blockedRemotes = names
        UserDefaults.standard.set(names, forKey: Key.blockedRemotes)
        onBlockedRemotesChange?(names)
    }

    func renewRemoteToken() {
        remoteToken = Self.makeToken()
        UserDefaults.standard.set(remoteToken, forKey: Key.remoteToken)
        onRemoteTokenChange?(remoteToken)
    }

    private static func makeToken() -> String {
        let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789") // Karışan 0/O, 1/I yok.
        return String((0..<8).map { _ in letters.randomElement()! })
    }

    var remoteSessionList: [String] {
        remoteSessionNames.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    @Published var fullScreenDockEnabled: Bool {
        didSet {
            UserDefaults.standard.set(fullScreenDockEnabled, forKey: Key.fullScreenDock)
            onFullScreenDockChange?(fullScreenDockEnabled)
        }
    }

    /// Windows App tam ekrandayken Dock (Berth'ün şeridi ve macOS'unki) açılsın mı. Kapalıyken
    /// (saptanmış) imleç Dock kenarından uzak tutulur (`FullScreenEdgeGuard`).
    @Published var fullScreenDockInWindowsApp: Bool {
        didSet {
            UserDefaults.standard.set(fullScreenDockInWindowsApp, forKey: Key.fullScreenDockInWindowsApp)
            onWindowsAppEdgesChange?()
        }
    }

    /// Windows App tam ekrandayken imleç üst kenara değince menü çubuğu ve pencere başlığı insin mi.
    @Published var fullScreenMenuBarInWindowsApp: Bool {
        didSet {
            UserDefaults.standard.set(fullScreenMenuBarInWindowsApp, forKey: Key.fullScreenMenuBarInWindowsApp)
            onWindowsAppEdgesChange?()
        }
    }
    var onWindowsAppEdgesChange: (() -> Void)?

    /// Pildeyken kapak kapalı ve harici monitör bağlıyken Mac uyumasın (`ClamshellSleep`).
    @Published var clamshellSleepEnabled: Bool {
        didSet {
            UserDefaults.standard.set(clamshellSleepEnabled, forKey: Key.clamshellSleep)
            onClamshellSleepChange?(clamshellSleepEnabled)
        }
    }
    /// Monitör bağlı değilken de uyunmasın (kapak kapalıyken de, boşta kalınca da).
    @Published var clamshellWithoutDisplay: Bool {
        didSet {
            UserDefaults.standard.set(clamshellWithoutDisplay, forKey: Key.clamshellWithoutDisplay)
            onClamshellSleepChange?(clamshellSleepEnabled)
        }
    }
    /// Monitörsüz kapak kapalı kalınca kaç dakika sonra uyusun (0: hiç uyumasın).
    @Published var clamshellLidTimeout: Int {
        didSet {
            UserDefaults.standard.set(clamshellLidTimeout, forKey: Key.clamshellLidTimeout)
            onClamshellSleepChange?(clamshellSleepEnabled)
        }
    }
    var onClamshellSleepNow: (() -> Void)?
    var onClamshellSleepChange: ((Bool) -> Void)?
    var onClamshellApproval: (() -> Void)?
    @Published var clamshellHelperState: ClamshellSleep.HelperState = .notRegistered
    @Published var clamshellHolding = false

    /// Dock otomatik gizliyken önizleme açık kaldıkça Dock gizlenmez.
    /// Berth'in ekran Dock'ları (`ScreenDocks`) ve macOS Dock'unun gizlenmesi (`SystemDockHider`).
    @Published var berthDockEnabled: Bool {
        didSet { UserDefaults.standard.set(berthDockEnabled, forKey: Key.berthDock); onBerthDockChange?() }
    }
    @Published var berthDockHidesSystem: Bool {
        didSet { UserDefaults.standard.set(berthDockHidesSystem, forKey: Key.berthDockHidesSystem); onBerthDockChange?() }
    }
    /// Ekran kimliği → ["shown": Bool, "edge": "bottom" | "left" | "right"].
    @Published var berthDockScreens: [String: [String: Any]] {
        didSet { UserDefaults.standard.set(berthDockScreens, forKey: Key.berthDockScreens); onBerthDockChange?() }
    }
    var berthDockConfigs: [String: ScreenDocks.ScreenConfig] {
        berthDockScreens.mapValues {
            ScreenDocks.ScreenConfig(shown: $0["shown"] as? Bool ?? true, edge: DockEdge(orientation: $0["edge"] as? String))
        }
    }
    func berthDockShown(_ key: String) -> Binding<Bool> {
        Binding(get: { self.berthDockScreens[key]?["shown"] as? Bool ?? true },
                set: { self.berthDockScreens[key, default: [:]]["shown"] = $0 })
    }
    func berthDockEdge(_ key: String) -> Binding<String> {
        Binding(get: { self.berthDockScreens[key]?["edge"] as? String ?? "bottom" },
                set: { self.berthDockScreens[key, default: [:]]["edge"] = $0 })
    }
    /// Sahne, arama ve önizleme yalnızca bulunulan ekranın pencerelerini göstersin.
    @Published var sceneCurrentDisplayOnly: Bool {
        didSet { UserDefaults.standard.set(sceneCurrentDisplayOnly, forKey: Key.sceneCurrentDisplayOnly); onBerthDockChange?() }
    }
    var onBerthDockChange: (() -> Void)?
    @Published var keepDockOpenDuringPreview: Bool {
        didSet { UserDefaults.standard.set(keepDockOpenDuringPreview, forKey: Key.keepDockOpen) }
    }

    /// Harici farede hız ve ivme ayrı (`MouseTuner`). Kapalıyken hiçbir fareye dokunulmaz.
    @Published var mouseTuneEnabled: Bool {
        didSet { UserDefaults.standard.set(mouseTuneEnabled, forKey: Key.mouseTune); onMouseTuneChange?() }
    }
    /// Farenin ürün adı → ayarı. Ayarı olmayan fare macOS'un kendi ayarıyla çalışır.
    @Published var mouseProfiles: [String: MouseProfile] {
        didSet {
            UserDefaults.standard.set(mouseProfiles.mapValues(\.dictionary), forKey: Key.mouseProfiles)
            onMouseTuneChange?()
        }
    }
    /// `MouseTuner`dan (kaydedilmez).
    @Published var connectedMice: [String] = []
    @Published var mouseStatuses: [String: MouseTuner.Status] = [:]

    /// Windows App öndeyken harici klavyelerin macOS niteleme tuşu eşlemesi kalkar (`RemoteKeyboardMapping`).
    @Published var remoteKeyboardLift: Bool {
        didSet { UserDefaults.standard.set(remoteKeyboardLift, forKey: Key.remoteKeyboardLift); onRemoteKeyboardLiftChange?(remoteKeyboardLift) }
    }

    /// İmleç ekranın sol/sağ kenarına değince masaüstü değişir (`EdgeSwitchMonitor`).
    @Published var edgeSwitchEnabled: Bool {
        didSet { UserDefaults.standard.set(edgeSwitchEnabled, forKey: Key.edgeSwitch); onEdgeSwitchChange?() }
    }
    /// Geçiş için basılı tutulacak niteleme tuşları; boşsa kenara değmek yeter.
    @Published var edgeSwitchHold: EdgeSwitch.HoldKeys {
        didSet { UserDefaults.standard.set(edgeSwitchHold.rawValue, forKey: Key.edgeSwitchHold); onEdgeSwitchChange?() }
    }
    /// Kenarın dikeyde ortadaki etkin oranı.
    @Published var edgeSwitchBand: Double {
        didSet { UserDefaults.standard.set(edgeSwitchBand, forKey: Key.edgeSwitchBand); onEdgeSwitchChange?() }
    }

    /// Fare tekerleği Windows gibi: her çentik sabit satır (`ScrollWheelTuner`).
    @Published var scrollWheelEnabled: Bool {
        didSet { UserDefaults.standard.set(scrollWheelEnabled, forKey: Key.scrollWheel); onScrollWheelChange?() }
    }
    @Published var scrollLines: Int {
        didSet { UserDefaults.standard.set(scrollLines, forKey: Key.scrollLines); onScrollWheelChange?() }
    }

    var mouseTuneConfig: MouseTuner.Config {
        MouseTuner.Config(enabled: mouseTuneEnabled, profiles: mouseProfiles)
    }

    @Published private(set) var shortcut: Shortcut
    @Published private(set) var swapShortcut: Shortcut
    @Published var swapShortcutEnabled: Bool {
        didSet {
            UserDefaults.standard.set(swapShortcutEnabled, forKey: Key.swapShortcutEnabled)
            onSwapShortcutEnabledChange?(swapShortcutEnabled)
        }
    }
    /// Tek başına basılınca yer değiştiren değiştirici tuş (ör. sağ Option).
    @Published var swapSoloKey: SoloModifierKey {
        didSet {
            UserDefaults.standard.set(swapSoloKey.rawValue, forKey: Key.swapSoloKey)
            onSwapSoloKeyChange?(swapSoloKey)
        }
    }
    var onSwapSoloKeyChange: ((SoloModifierKey) -> Void)?
    /// Yer değiştirirken bölgedeki tüm pencereler mi (üst üste duranlar), yalnız üstteki mi.
    @Published var swapWholeRegion: Bool {
        didSet { UserDefaults.standard.set(swapWholeRegion, forKey: Key.swapWholeRegion) }
    }
    /// Tek başına basılınca bölgedeki pencereler arasında geçen değiştirici tuş.
    @Published var cycleSoloKey: SoloModifierKey {
        didSet {
            UserDefaults.standard.set(cycleSoloKey.rawValue, forKey: Key.cycleSoloKey)
            onCycleSoloKeyChange?(cycleSoloKey)
        }
    }
    var onCycleSoloKeyChange: ((SoloModifierKey) -> Void)?
    /// Yan yana iki bölgenin arasında bölme tutamacı (`SplitHandles`).
    @Published var splitHandleEnabled: Bool {
        didSet { UserDefaults.standard.set(splitHandleEnabled, forKey: Key.splitHandle); onSplitHandleChange?() }
    }
    @Published var splitHandlePosition: SplitHandles.Position {
        didSet { UserDefaults.standard.set(splitHandlePosition.rawValue, forKey: Key.splitHandlePosition); onSplitHandleChange?() }
    }
    /// Tutamaç dururken ince çizgi görünsün mü (görünmezse imleç gelince açılır).
    @Published var splitHandleLineVisible: Bool {
        didSet { UserDefaults.standard.set(splitHandleLineVisible, forKey: Key.splitHandleLine); onSplitHandleChange?() }
    }
    var onSplitHandleChange: (() -> Void)?
    /// Menü çubuğunda bölge kontrolü (`RegionMenu`).
    @Published var regionMenuEnabled: Bool {
        didSet { UserDefaults.standard.set(regionMenuEnabled, forKey: Key.regionMenu); onRegionMenuChange?() }
    }
    var onRegionMenuChange: (() -> Void)?
    /// Ekrana sabitlenen bölge paleti (`RegionPalette`); düğmeler tıkla mı üzerinde durunca mı.
    @Published var regionPaletteEnabled: Bool {
        didSet { UserDefaults.standard.set(regionPaletteEnabled, forKey: Key.regionPalette); onRegionPaletteChange?() }
    }
    @Published var regionPaletteHover: Bool {
        didSet { UserDefaults.standard.set(regionPaletteHover, forKey: Key.regionPaletteHover); onRegionPaletteChange?() }
    }
    /// Berth'in Dock simgesinde bölge menüsü (`RegionPalette`, Dock kipi).
    @Published var regionDockEnabled: Bool {
        didSet { UserDefaults.standard.set(regionDockEnabled, forKey: Key.regionDock); onRegionPaletteChange?() }
    }
    var onRegionPaletteChange: (() -> Void)?
    /// Katman geçişi yalnızca odaktaki uygulamanın pencereleri arasında mı.
    @Published var cycleSameAppOnly: Bool {
        didSet { UserDefaults.standard.set(cycleSameAppOnly, forKey: Key.cycleSameAppOnly) }
    }
    var onSwapShortcutChange: ((Shortcut) -> Bool)?
    var onSwapShortcutEnabledChange: ((Bool) -> Void)?
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published private(set) var launchAtLoginError: String?

    var onDockPreviewsChange: ((Bool) -> Void)?
    var onWindowPreviewsChange: ((Bool) -> Void)?
    var onTrackpadGesturesChange: (() -> Void)?
    var onHotCornerChange: ((ScreenCorner, Double) -> Void)?
    var onShortcutEnabledChange: ((Bool) -> Void)?
    var onRemoteBridgeChange: ((Bool) -> Void)?
    var onRemoteTokenChange: ((String) -> Void)?
    var onBlockedRemotesChange: (([String]) -> Void)?
    var onFullScreenDockChange: ((Bool) -> Void)?
    var onMouseTuneChange: (() -> Void)?
    var onEdgeSwitchChange: (() -> Void)?
    var onScrollWheelChange: (() -> Void)?
    var onRemoteKeyboardLiftChange: ((Bool) -> Void)?
    /// Kısayol alınabildiyse `true` döner.
    var onShortcutChange: ((Shortcut) -> Bool)?

    init() {
        let defaults = UserDefaults.standard
        dockPreviewsEnabled = defaults.object(forKey: Key.dockPreviews) as? Bool ?? true
        fullScreenDockEnabled = defaults.object(forKey: Key.fullScreenDock) as? Bool ?? true
        fullScreenDockInWindowsApp = defaults.object(forKey: Key.fullScreenDockInWindowsApp) as? Bool ?? false
        fullScreenMenuBarInWindowsApp = defaults.object(forKey: Key.fullScreenMenuBarInWindowsApp) as? Bool ?? false
        clamshellSleepEnabled = defaults.object(forKey: Key.clamshellSleep) as? Bool ?? false
        clamshellWithoutDisplay = defaults.object(forKey: Key.clamshellWithoutDisplay) as? Bool ?? false
        clamshellLidTimeout = defaults.object(forKey: Key.clamshellLidTimeout) as? Int ?? 0
        keepDockOpenDuringPreview = defaults.object(forKey: Key.keepDockOpen) as? Bool ?? true
        berthDockEnabled = defaults.object(forKey: Key.berthDock) as? Bool ?? false
        berthDockHidesSystem = defaults.object(forKey: Key.berthDockHidesSystem) as? Bool ?? true
        berthDockScreens = defaults.dictionary(forKey: Key.berthDockScreens) as? [String: [String: Any]] ?? [:]
        sceneCurrentDisplayOnly = defaults.object(forKey: Key.sceneCurrentDisplayOnly) as? Bool ?? true
        otherAppsScrollEnabled = defaults.object(forKey: Key.otherAppsScroll) as? Bool ?? false
        // Eski açık/kapalı ayarı: kapalıysa kapalı kalır.
        if let saved = defaults.dictionary(forKey: Key.trackpadGestures) as? [String: String] {
            trackpadGestures = TrackpadGestureMap(dictionary: saved)
        } else {
            // İlk açılış ya da eski sürüm: sahne seçilen parmak sayısında, kalanı macOS'un yaptığı.
            let fingers = defaults.object(forKey: Key.trackpadFingers) as? Int
                ?? ((defaults.object(forKey: Key.trackpadGesture) as? Bool ?? true) ? 3 : 0)
            let migrated = TrackpadGestureMap.migrated(sceneFingers: fingers, system: SystemTrackpad.gestures)
            trackpadGestures = migrated
            defaults.set(migrated.dictionary, forKey: Key.trackpadGestures)
        }
        hotCorner = defaults.string(forKey: Key.hotCorner).flatMap(ScreenCorner.init(rawValue:)) ?? .none
        hotCornerDelay = defaults.object(forKey: Key.hotCornerDelay) as? Double ?? 0
        shortcutEnabled = defaults.object(forKey: Key.shortcutEnabled) as? Bool ?? true
        remoteBridgeEnabled = defaults.object(forKey: Key.remoteBridge) as? Bool ?? false
        inputShareEnabled = defaults.object(forKey: Key.inputShare) as? Bool ?? false
        inputShareSides = defaults.dictionary(forKey: Key.inputShareSides) as? [String: String] ?? [:]
        inputShareClipboard = defaults.object(forKey: Key.inputShareClipboard) as? Bool ?? true
        let token = defaults.string(forKey: Key.remoteToken).flatMap { $0.isEmpty ? nil : $0 } ?? Self.makeToken()
        defaults.set(token, forKey: Key.remoteToken)
        remoteToken = token
        // Varsayılan boş: Windows App yapay değiştirici tuşları iletmiyor (ölçüldü), tuşla yönlendirme
        // çalışmıyor. Ağ üzerinden yönlendirme gelene kadar hareket Mac'te kalır.
        remoteSessionNames = defaults.string(forKey: Key.remoteSessions) ?? ""
        blockedRemotes = defaults.stringArray(forKey: Key.blockedRemotes) ?? []
        remoteSessionAliases = defaults.dictionary(forKey: Key.sessionAliases) as? [String: String] ?? [:]
        mouseTuneEnabled = defaults.object(forKey: Key.mouseTune) as? Bool ?? false
        var profiles = (defaults.dictionary(forKey: Key.mouseProfiles) as? [String: [String: Any]] ?? [:]).mapValues(MouseProfile.init(dictionary:))
        if let name = defaults.string(forKey: Key.mouseName), !name.isEmpty, profiles[name] == nil {
            profiles[name] = MouseProfile(speed: defaults.object(forKey: Key.mouseSpeed) as? Double ?? MouseTune.defaultSpeed,
                                          acceleration: defaults.object(forKey: Key.mouseAcceleration) as? Double ?? MouseTune.defaultAcceleration)
            defaults.set(profiles.mapValues(\.dictionary), forKey: Key.mouseProfiles)
        }
        for key in [Key.mouseName, Key.mouseSpeed, Key.mouseAcceleration] { defaults.removeObject(forKey: key) }
        mouseProfiles = profiles
        edgeSwitchEnabled = defaults.object(forKey: Key.edgeSwitch) as? Bool ?? false
        remoteKeyboardLift = defaults.object(forKey: Key.remoteKeyboardLift) as? Bool ?? false
        edgeSwitchBand = defaults.object(forKey: Key.edgeSwitchBand) as? Double ?? EdgeSwitch.defaultBand
        edgeSwitchHold = EdgeSwitch.HoldKeys(rawValue: defaults.integer(forKey: Key.edgeSwitchHold))
        scrollWheelEnabled = defaults.object(forKey: Key.scrollWheel) as? Bool ?? false
        scrollLines = defaults.object(forKey: Key.scrollLines) as? Int ?? ScrollWheel.defaultLines
        // İlk açılışta izin istenmez: izni zaten verilmişse açık, yoksa kapalı başlar.
        windowPreviewsEnabled = defaults.object(forKey: Key.windowPreviews) as? Bool ?? Permissions.screenRecording
        if let data = defaults.data(forKey: Key.shortcut),
           let saved = try? JSONDecoder().decode(Shortcut.self, from: data) {
            shortcut = saved
        } else {
            shortcut = .standard
        }
        if let data = defaults.data(forKey: Key.swapShortcut),
           let saved = try? JSONDecoder().decode(Shortcut.self, from: data) {
            swapShortcut = saved
        } else {
            swapShortcut = .swapStandard
        }
        swapShortcutEnabled = defaults.object(forKey: Key.swapShortcutEnabled) as? Bool ?? true
        swapSoloKey = defaults.string(forKey: Key.swapSoloKey).flatMap(SoloModifierKey.init(rawValue:)) ?? .off
        swapWholeRegion = defaults.object(forKey: Key.swapWholeRegion) as? Bool ?? true
        cycleSoloKey = defaults.string(forKey: Key.cycleSoloKey).flatMap(SoloModifierKey.init(rawValue:)) ?? .off
        cycleSameAppOnly = defaults.object(forKey: Key.cycleSameAppOnly) as? Bool ?? false
        splitHandleEnabled = defaults.object(forKey: Key.splitHandle) as? Bool ?? false
        splitHandlePosition = defaults.string(forKey: Key.splitHandlePosition).flatMap(SplitHandles.Position.init(rawValue:)) ?? .top
        splitHandleLineVisible = defaults.object(forKey: Key.splitHandleLine) as? Bool ?? true
        regionMenuEnabled = defaults.object(forKey: Key.regionMenu) as? Bool ?? false
        regionPaletteEnabled = defaults.object(forKey: Key.regionPalette) as? Bool ?? false
        regionPaletteHover = defaults.object(forKey: Key.regionPaletteHover) as? Bool ?? false
        regionDockEnabled = defaults.object(forKey: Key.regionDock) as? Bool ?? false
    }

    func setSwapShortcut(_ next: Shortcut) -> Bool {
        guard onSwapShortcutChange?(next) ?? false else { return false }
        swapShortcut = next
        if let data = try? JSONEncoder().encode(next) {
            UserDefaults.standard.set(data, forKey: Key.swapShortcut)
        }
        return true
    }

    func setShortcut(_ next: Shortcut) -> Bool {
        guard onShortcutChange?(next) ?? false else { return false }
        shortcut = next
        if let data = try? JSONEncoder().encode(next) {
            UserDefaults.standard.set(data, forKey: Key.shortcut)
        }
        return true
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

// MARK: - Pencere

/// Ayarlar penceresinin düzenler sekmesinden uygulamaya giden istekler.
struct LayoutActions {
    var restore: (WorkspaceLayout) -> Void
    var saveCurrent: () -> Void
    /// Kısayol başka bir yerde (bu uygulama dahil) kullanılmıyorsa true.
    var isHotKeyFree: (WorkspaceLayout.HotKey) -> Bool
}

@MainActor
final class SettingsWindowController {
    private let store: ArrangementStore
    private let settings: AppSettings
    private let layouts: WorkspaceLayoutStore
    private let layoutActions: LayoutActions
    private var window: NSWindow?

    init(store: ArrangementStore, settings: AppSettings, layouts: WorkspaceLayoutStore, layoutActions: LayoutActions) {
        self.store = store
        self.settings = settings
        self.layouts = layouts
        self.layoutActions = layoutActions
    }

    private var closeObserver: NSObjectProtocol?

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        if !window.isVisible { window.center() }
        // Berth normalde Dock'ta görünmez; ayarlar açıkken başka bir pencereye geçilince pencere
        // arkada kaybolmasın diye Dock'ta ve Cmd-Tab'de görünür, kapanınca eski haline döner.
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
            NSApp.mainMenu = Self.makeMainMenu()
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Ayarlar açıkken menü çubuğunda görünen kısa menü; düzen menüsü metin alanlarında
    /// kopyala/yapıştır kısayollarının çalışması için gerekli.
    private static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: tx("Berth'ü Gizle", "Hide Berth"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: tx("Berth'ten Çık", "Quit Berth"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: tx("Düzen", "Edit"))
        editMenu.addItem(withTitle: tx("Geri Al", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: tx("Yinele", "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: tx("Kes", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: tx("Kopyala", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: tx("Yapıştır", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: tx("Tümünü Seç", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: tx("Pencere", "Window"))
        windowMenu.addItem(withTitle: tx("Kapat", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: tx("Küçült", "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        return main
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings, store: store, layouts: layouts, layoutActions: layoutActions)))
        // Başlık bölümün adıdır (navigationTitle); o gelene kadar boş başlık "Adsız" görünmesin.
        window.title = "Berth"
        // Bölünmüş görünüm araç çubuğunu başlıkla birleştirir: Sistem Ayarları gibi.
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated {
                NSApp.setActivationPolicy(.accessory)
                NSApp.mainMenu = nil
            }
        }
        return window
    }
}

// MARK: - Görünüm

/// Ayarların bölümleri: Sistem Ayarları'ndaki gibi solda renkli simgeleriyle.
enum SettingsPage: String, CaseIterable, Identifiable {
    case opening, pinned, layouts, windows, trackpad, mouse, general, permissions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .opening: return tx("Açılış", "Opening")
        case .pinned: return tx("Sabit uygulamalar", "Pinned apps")
        case .layouts: return tx("Çalışma düzenleri", "Workspace layouts")
        case .windows: return tx("Windows bağlantısı", "Windows connection")
        case .trackpad: return "Trackpad"
        case .mouse: return tx("Fare ve klavye", "Mouse & keyboard")
        case .general: return tx("Genel", "General")
        case .permissions: return tx("İzinler", "Permissions")
        }
    }

    var symbol: String {
        switch self {
        case .opening: return "rectangle.3.group.fill"
        case .pinned: return "pin.fill"
        case .layouts: return "square.grid.3x2.fill"
        case .windows: return "pc"
        case .trackpad: return "hand.point.up.left.fill"
        case .mouse: return "keyboard.fill"
        case .general: return "gearshape.fill"
        case .permissions: return "lock.shield.fill"
        }
    }

    var tint: Color {
        switch self {
        case .opening: return .blue
        case .pinned: return .orange
        case .layouts: return .purple
        case .windows: return .teal
        case .trackpad: return .green
        case .mouse: return .pink
        case .general: return .gray
        case .permissions: return .indigo
        }
    }
}

extension Notification.Name {
    /// Ayarlarda bir bölümü açar; nesne `SettingsPage.rawValue`.
    static let showSettingsPage = Notification.Name("berth.showSettingsPage")
}

private struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var store: ArrangementStore
    @ObservedObject var layouts: WorkspaceLayoutStore
    let layoutActions: LayoutActions
    @State private var page: SettingsPage = .opening

    var body: some View {
        NavigationSplitView {
            List(SettingsPage.allCases, selection: $page) { item in
                Label {
                    Text(item.title)
                } icon: {
                    SidebarIcon(symbol: item.symbol, tint: item.tint)
                }
                .tag(item)
            }
            .frame(minWidth: 230)
            .navigationSplitViewColumnWidth(min: 230, ideal: 240, max: 260)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            content
                .navigationTitle(page.title)
        }
        .frame(width: 820, height: 600)
        .onReceive(NotificationCenter.default.publisher(for: .showSettingsPage)) { note in
            if let raw = note.object as? String, let next = SettingsPage(rawValue: raw) { page = next }
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .opening: OpenTab(settings: settings)
        case .pinned: ArrangementTab(store: store)
        case .layouts: LayoutsTab(layouts: layouts, actions: layoutActions)
        case .windows: WindowsTab(settings: settings)
        case .trackpad: TrackpadTab(settings: settings)
        case .mouse: MouseTab(settings: settings)
        case .general: UsageTab(settings: settings)
        case .permissions: PermissionsTab(settings: settings)
        }
    }
}

/// Sistem Ayarları'ndaki gibi renkli kare içinde beyaz simge.
private struct SidebarIcon: View {
    let symbol: String
    let tint: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(tint.gradient)
            .frame(width: 22, height: 22)
            .overlay(Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white))
    }
}

/// Ekran köşesi seçici: küçük bir ekran çizimi, köşesine tıklayınca seçilir; seçili köşeye
/// yeniden tıklamak kapatır.
private struct HotCornerPicker: View {
    @Binding var corner: ScreenCorner

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.secondary.opacity(0.6), lineWidth: 1.5))
                    .overlay(alignment: .top) {
                        Rectangle().fill(.secondary.opacity(0.18)).frame(height: 9).clipShape(UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8))
                    }
                    .overlay(alignment: .bottom) {
                        Capsule().fill(.secondary.opacity(0.25)).frame(width: 70, height: 8).padding(.bottom, 6)
                    }
                    .frame(width: 168, height: 100)
                ForEach([ScreenCorner.topLeft, .topRight, .bottomLeft, .bottomRight], id: \.self) { item in
                    dot(item)
                        .offset(x: item == .topLeft || item == .bottomLeft ? -84 : 84,
                                y: item == .topLeft || item == .topRight ? -50 : 50)
                }
            }
            .frame(width: 190, height: 122)
            Text(corner.label).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func dot(_ item: ScreenCorner) -> some View {
        let on = corner == item
        return Button {
            corner = on ? .none : item
        } label: {
            Circle()
                .fill(on ? Color.accentColor : Color(nsColor: .windowBackgroundColor))
                .overlay(Circle().strokeBorder(on ? Color.accentColor : .secondary, lineWidth: 1.5))
                .frame(width: 18, height: 18)
                .contentShape(Circle().inset(by: -8))
        }
        .buttonStyle(.plain)
        .help(item.label)
    }
}

private struct OpenTab: View {
    @ObservedObject var settings: AppSettings
    @State private var recording = false
    @State private var shortcutMessage: String?
    @State private var monitor: Any?

    var body: some View {
        Form {
            Section {
                Toggle(tx("Klavye kısayoluyla aç", "Open with a keyboard shortcut"), isOn: $settings.shortcutEnabled)
                LabeledContent(tx("Kısayol", "Shortcut")) {
                    HStack(spacing: 8) {
                        Text(recording ? tx("Bir kısayola basın…", "Press a shortcut…") : settings.shortcut.display)
                            .monospacedDigit()
                            .foregroundStyle(recording ? .secondary : .primary)
                        Button(recording ? tx("Vazgeç", "Cancel") : tx("Değiştir", "Change")) { toggleRecording() }
                    }
                }
                .disabled(!settings.shortcutEnabled)
                if let shortcutMessage {
                    Text(shortcutMessage).font(.callout).foregroundStyle(.red)
                }
            } header: {
                Text(tx("Klavye", "Keyboard"))
            } footer: {
                Text(tx("Aynı kısayol sahne açıkken kapatır. Menü çubuğu simgesine tıklamak da açar ya da kapatır.", "The same shortcut closes the scene when it's open. Clicking the menu bar icon also opens or closes it."))
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section {
                Toggle(tx("Kısayolla yan yana pencerelerin yerini değiştir", "Swap side-by-side windows with a shortcut"), isOn: $settings.swapShortcutEnabled)
                ShortcutRecorderRow(display: settings.swapShortcut.display) { settings.setSwapShortcut($0) }
                    .disabled(!settings.swapShortcutEnabled)
                Picker(tx("Tek tuşla", "Single key"), selection: $settings.swapSoloKey) {
                    ForEach(SoloModifierKey.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker(tx("Yer değiştirirken", "When swapping"), selection: $settings.swapWholeRegion) {
                    Text(tx("Bölgedeki tüm pencereler", "All windows in the area")).tag(true)
                    Text(tx("Yalnız üstteki pencere", "Only the top window")).tag(false)
                }
                Picker(tx("Bölgede katman geçişi (tek tuş)", "Cycle layers in the area (single key)"), selection: $settings.cycleSoloKey) {
                    ForEach(SoloModifierKey.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker(tx("Geçişe dahil", "Cycle through"), selection: $settings.cycleSameAppOnly) {
                    Text(tx("Bölgedeki tüm uygulamalar", "All apps in the area")).tag(false)
                    Text(tx("Yalnız odaktaki uygulama", "Only the focused app")).tag(true)
                }
                Toggle(tx("Dock'taki Berth simgesinde bölge menüsü (tıkla: yer değiştir)", "Area menu on Berth's Dock icon (click: swap)"), isOn: $settings.regionDockEnabled)
                if settings.regionDockEnabled {
                    Text(tx("Berth'i Uygulamalar klasöründen Dock'a sürükleyip bırakın.", "Drag Berth from Applications to the Dock."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle(tx("Ekrana sabitlenen yuvarlak simge (tıkla: yer değiştir, üzerine gel: menü, sürükle: taşı)", "Pinned round button (click: swap, hover: menu, drag: move)"), isOn: $settings.regionPaletteEnabled)
                if settings.regionPaletteEnabled || settings.regionDockEnabled {
                    Picker(tx("Palet düğmeleri", "Palette buttons"), selection: $settings.regionPaletteHover) {
                        Text(tx("Tıklayınca", "On click")).tag(false)
                        Text(tx("Tıklayınca ya da üzerinde durunca (0,4 sn)", "On click or hover (0.4 s)")).tag(true)
                    }
                }
                Toggle(tx("Menü çubuğunda ⇄ simgesi: üzerinde durunca yer değiştir, tıklayınca bölgeler", "⇄ in the menu bar: hover to swap, click for areas"), isOn: $settings.regionMenuEnabled)
                Toggle(tx("Bölme çizgisinde tutamaç göster", "Show a handle on the divider"), isOn: $settings.splitHandleEnabled)
                if settings.splitHandleEnabled {
                    Picker(tx("Tutamacın yeri", "Handle position"), selection: $settings.splitHandlePosition) {
                        ForEach(SplitHandles.Position.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Toggle(tx("Dururken ince çizgi olarak görünsün", "Show as a thin line when idle"), isOn: $settings.splitHandleLineVisible)
                }
            } header: {
                Text(tx("Yan yana pencereler", "Side-by-side windows"))
            } footer: {
                Text(tx("Odaktaki pencere ile ekranın öbür yarısındaki pencere yer değiştirir; aradaki çizgiyi kaydırdıysanız oran korunur. Sola gelen pencere öne alınır. Menü çubuğundaki hızlı işlemlerden de yapılabilir. Microsoft klavyelerdeki emoji tuşu ⌃⌥⇧⌘Space gönderir: kısayol olarak kaydedilebilir. Bölge, ekranın o yarısında üst üste duran pencerelerdir. Katman geçişi bölgedeki en alttaki pencereyi öne alır; tekrarlandıkça hepsi sırayla gelir. Tutamaç, yan yana iki bölgenin arasındaki çizgide durur: üzerine gelince ◀ ⇄ ▶ düğmeleri açılır; sürükleyince çizgi kayar ve iki taraf birlikte boyutlanır, çift tık eşitler. Tek tuş, tek başına kısa basılıp bırakılınca çalışır; o tuşla karakter yazmak tetiklemez. Microsoft klavyede AltGr, Ctrl/⌘ eşlemesine göre sağ ⌃ olabilir. Windows App öndeyken ikisi de devre dışıdır, tuşlar Windows'a gider.", "The focused window and the window on the other half of the screen swap places; if you moved the divider, the split is kept. The window that lands on the left comes to the front. Also available from the quick actions in the menu bar. The emoji key on Microsoft keyboards sends ⌃⌥⇧⌘Space, so it can be recorded as the shortcut. The area is the windows stacked on that half of the screen. Cycling brings the bottom window of the area to the front; repeat to go through them all. The handle sits on the line between two side-by-side areas: hover for ◀ ⇄ ▶; drag it to move the divider and resize both sides, double-click to make them even. The single key works when tapped on its own; typing characters with it doesn't trigger it. On a Microsoft keyboard AltGr may act as right ⌃, depending on your modifier mapping. Both are off while Windows App is in front, so the keys go to Windows."))
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section {
                LabeledContent(tx("Sahneyi açan hareket", "Gesture that opens the scene")) {
                    HStack(spacing: 8) {
                        Text(sceneGestureSummary).foregroundStyle(.secondary)
                        Button(tx("Değiştir", "Change")) {
                            NotificationCenter.default.post(name: .showSettingsPage, object: SettingsPage.trackpad.rawValue)
                        }
                    }
                }
            } header: {
                Text("Trackpad")
            }

            Section {
                HStack {
                    Spacer()
                    HotCornerPicker(corner: $settings.hotCorner)
                    Spacer()
                }
                Picker(tx("Köşede bekleme", "Delay in corner"), selection: $settings.hotCornerDelay) {
                    Text(tx("Hemen", "Immediately")).tag(0.0)
                    Text(tx("0,25 sn", "0.25 s")).tag(0.25)
                    Text(tx("0,5 sn", "0.5 s")).tag(0.5)
                    Text(tx("1 sn", "1 s")).tag(1.0)
                }
                .disabled(settings.hotCorner == .none)
                if let conflict = HotCornerMonitor.systemAction(at: settings.hotCorner) {
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(tx("macOS bu köşeye \(conflict) atamış; ikisi birlikte açılır. Sistem Ayarları > Masaüstü ve Dock > Sıcak Köşeler'den kaldırabilirsiniz.", "macOS has assigned \(conflict) to this corner; both will open. You can remove it in System Settings > Desktop & Dock > Hot Corners."))
                            .font(.callout)
                        Spacer()
                        Button(tx("Aç", "Open")) { SystemTrackpad.openHotCornerSettings() }
                    }
                }
            } header: {
                Text(tx("Sıcak köşe", "Hot corner"))
            } footer: {
                Text(tx("Köşeye tıklayarak seç; seçili köşeye yeniden tıklamak kapatır. İmleç köşeye gelince sahne açılır, açıksa kapanır. Fare düğmesi basılıyken tetiklenmez.", "Click a corner to choose it; click the chosen corner again to turn it off. Moving the pointer into the corner opens the scene, or closes it if open. Not triggered while a mouse button is held."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onDisappear { stopRecording() }
    }

    private var sceneGestureSummary: String {
        let cells = TrackpadGestureMap.fingerCounts.flatMap { fingers in
            SwipeDirection.allCases.compactMap { direction in
                settings.trackpadGestures[fingers, direction] == .scene ? TrackpadTab.gestureName(fingers: fingers, direction: direction) : nil
            }
        }
        return cells.isEmpty ? tx("Yok", "None") : cells.joined(separator: ", ")
    }

    private func toggleRecording() {
        if recording {
            stopRecording()
            return
        }
        shortcutMessage = nil
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            capture(event)
            return nil
        }
    }

    private func stopRecording() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func capture(_ event: NSEvent) {
        if Int(event.keyCode) == kVK_Escape {
            stopRecording()
            return
        }
        let flags = event.modifierFlags
        let control = flags.contains(.control)
        let option = flags.contains(.option)
        let shift = flags.contains(.shift)
        let command = flags.contains(.command)
        guard ShortcutFormat.isAcceptable(control: control, option: option, shift: shift, command: command) else {
            shortcutMessage = tx("Kısayolda ⌃, ⌥ ya da ⌘ tuşlarından biri olmalı.", "A shortcut needs ⌃, ⌥ or ⌘.")
            return
        }

        var carbon = 0
        if control { carbon |= controlKey }
        if option { carbon |= optionKey }
        if shift { carbon |= shiftKey }
        if command { carbon |= cmdKey }

        let key = Int(event.keyCode) == kVK_Space
            ? "Space"
            : (event.charactersIgnoringModifiers ?? "").uppercased(with: Locale(identifier: "tr_TR"))
        let next = Shortcut(
            keyCode: UInt32(event.keyCode),
            carbonModifiers: UInt32(carbon),
            display: ShortcutFormat.display(control: control, option: option, shift: shift, command: command, key: key)
        )
        stopRecording()
        if !settings.setShortcut(next) {
            shortcutMessage = tx("\(next.display) başka bir uygulamada kullanılıyor.", "\(next.display) is used by another app.")
        }
    }
}

private struct WindowsTab: View {
    @ObservedObject var settings: AppSettings

    private var macName: String { Host.current().localizedName ?? ProcessInfo.processInfo.hostName }
    /// Tailscale'i olmayan bilgisayarlar için: `<yerel ad>.local` ve yerel ağ IP adresleri.
    private var localAddresses: [String] {
        let bonjour = SCDynamicStoreCopyLocalHostName(nil).map { "\($0 as String).local" }
        return (bonjour.map { [$0] } ?? []) + RemoteBridge.localAddresses()
    }
    private var connected: Bool { settings.remoteBridgeEnabled && !settings.connectedRemotes.isEmpty }
    private var statusColor: Color { connected ? .green : settings.remoteBridgeEnabled ? .orange : .secondary }
    private var statusLabel: String { connected ? tx("Bağlı", "Connected") : settings.remoteBridgeEnabled ? tx("Bekleniyor", "Waiting") : tx("Kapalı", "Off") }
    private var statusDetail: String {
        if connected { return settings.connectedRemotes.joined(separator: ", ") }
        if !settings.trackpadGestures.opensScene { return tx("Trackpad'de sahneyi açan hareket yok; önce Trackpad sayfasında birini seçin.", "No trackpad gesture opens the scene; choose one on the Trackpad page first.") }
        return settings.remoteBridgeEnabled ? tx("Windows'taki uygulamanın bağlanması bekleniyor.", "Waiting for Berth on Windows to connect.") : tx("Windows'a hareket gönderilmiyor.", "Gestures aren't sent to Windows.")
    }

    private var shareStatus: String {
        switch settings.inputShareState {
        case .off: return tx("Kapalı", "Off")
        case .waiting: return tx("Windows'taki Berth'in bağlanması bekleniyor", "Waiting for Berth on Windows to connect")
        case .connected(let names): return tx("Bağlı: \(names.joined(separator: ", "))", "Connected: \(names.joined(separator: ", "))")
        case .remote(let name, _): return tx("Klavye ve fare şu an \(name) bilgisayarında", "Keyboard and mouse are on \(name) now")
        }
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    SidebarIcon(symbol: "pc", tint: .teal)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tx("Durum", "Status"))
                        Text(statusDetail).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        Circle().fill(statusColor).frame(width: 8, height: 8)
                        Text(statusLabel).font(.callout)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .overlay(Capsule().strokeBorder(statusColor.opacity(0.8), lineWidth: 1))
                }
            }
            Section {
                Toggle(tx("Windows App oturumunda hareketi Windows'a gönder", "Send the gesture to Windows in Windows App sessions"), isOn: $settings.remoteBridgeEnabled)
                    .disabled(!settings.trackpadGestures.opensScene)
                Toggle(tx("Windows App öndeyken harici klavyelerin niteleme tuşu eşlemesini kaldır", "Lift external keyboards' modifier key mapping while Windows App is in front"),
                       isOn: $settings.remoteKeyboardLift)
                Text(tx("Windows klavyesinde macOS için yapılan eşleme (Ctrl → ⌘ gibi) uzak masaüstünde kalkar, tuşlar karşıya kendi adlarıyla gider. Windows App arkaya geçince eşleme geri gelir. Dahili klavyeye dokunulmaz.",
                        "A Mac mapping on a Windows keyboard (like Ctrl → ⌘) is lifted in the remote desktop, so keys reach Windows as labeled. It comes back when Windows App moves to the background. The built-in keyboard isn't touched."))
                    .font(.callout).foregroundStyle(.secondary)
                if settings.remoteBridgeEnabled || settings.inputShareEnabled {
                    if settings.remoteBridgeEnabled, !settings.remoteSessionNames.isEmpty {
                        TextField(tx("Oturum adları", "Session names"), text: $settings.remoteSessionNames, prompt: Text(tx("Boşsa: bu Mac'e bağlı Windows'larla eşleşen oturumlar", "If empty: sessions matching a Windows PC connected to this Mac")))
                    }
                    LabeledContent(tx("Bu Mac'in adı", "This Mac's name")) {
                        HStack(spacing: 6) {
                            Text(macName).textSelection(.enabled)
                            CopyButton(value: macName)
                        }
                    }
                    LabeledContent(tx("Eşleştirme kodu", "Pairing code")) {
                        HStack(spacing: 8) {
                            Text(settings.remoteToken).font(.body.monospaced()).textSelection(.enabled)
                            CopyButton(value: settings.remoteToken)
                            Button(tx("Yenile", "Renew")) { settings.renewRemoteToken() }
                        }
                    }
                    LabeledContent(tx("Yerel ağ adresi", "Local network address")) {
                        VStack(alignment: .trailing, spacing: 4) {
                            ForEach(localAddresses, id: \.self) { address in
                                HStack(spacing: 6) {
                                    Text(address).font(.body.monospaced()).textSelection(.enabled)
                                    CopyButton(value: address)
                                }
                            }
                        }
                    }
                }
            } header: {
                Text(tx("Uzak masaüstü (Windows)", "Remote desktop (Windows)"))
            } footer: {
                Text(tx("Windows'taki Berth ayarlarına bu Mac'in adını ve kodu girin; bağlantıyı Windows'taki uygulama kurar. Ad bulunamıyorsa ya da bir VPN kullanıyorsanız, aynı ağdaki veya aynı modeme bağlı bilgisayardan bağlanmak için Mac'in adı yerine yerel ağ adresini (.local ya da IP) yazın. Birden çok Windows aynı kodla bağlanabilir. Windows App'te o oturum öndeyken yukarı kaydırma oradaki sahneyi açar ya da kapatır. Uygulamanın kurulu olmadığı oturumlarda Mac'in sahnesi açılır.", "Enter this Mac's name and the code in Berth's settings on Windows; the PC makes the connection. If the name can't be found or you use a VPN, enter the local network address (.local or IP) instead of the Mac's name to connect from a PC on the same network or router. Several Windows PCs can connect with the same code. While that session is in front in Windows App, swiping up opens or closes the scene there. In sessions without Berth, the Mac's scene opens."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section {
                Toggle(tx("Bu Mac'in klavyesini ve faresini Windows ile paylaş", "Share this Mac's keyboard and mouse with Windows"), isOn: $settings.inputShareEnabled)
                if settings.inputShareEnabled {
                    ForEach(settings.inputShareSides.keys.sorted(), id: \.self) { name in
                        Picker(name, selection: settings.inputShareSide(for: name)) {
                            Text(tx("Monitörün solunda (⌃⌥2)", "Left of the monitor (⌃⌥2)")).tag("left")
                            Text(tx("Monitörün sağında (⌃⌥3)", "Right of the monitor (⌃⌥3)")).tag("right")
                        }
                    }
                    Toggle(tx("Panoyu eşitle (kopyala-yapıştır)", "Sync the clipboard (copy and paste)"), isOn: $settings.inputShareClipboard)
                    LabeledContent(tx("Durum", "Status")) {
                        Text(shareStatus).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(tx("Klavye ve fare paylaşımı", "Keyboard and mouse sharing"))
            } footer: {
                Text(tx("⌃⌥1 Mac'e, ⌃⌥2 soldaki, ⌃⌥3 sağdaki bilgisayara geçirir (Mac klavyesinde boşluğun yanındaki tuş + Option; Windows klavyesinde Ctrl+Alt). Mac'te Shift basılıyken imleci sol ya da sağ kenara itmek o yandaki bilgisayara; Windows'ta Shift basılıyken alt kenar ya da dış kenar (soldakinin solu, sağdakinin sağı) Mac'e, iç kenar öbür bilgisayara geçirir. Esc'e bir saniyede üç kez basmak da Mac'e döndürür. Windows'taki Berth'te bu Mac'in adresini ve kodu girip \"Mac'in klavyesini ve faresini kullan\"ı açın. Bağlantı şifrelidir, kod ağdan geçmez. Üç parmak hareketleri, ses ve parlaklık tuşları Mac'te kalır.",
                        "⌃⌥1 switches to the Mac, ⌃⌥2 to the left PC and ⌃⌥3 to the right PC (on a Mac keyboard the key next to the space bar plus Option; on a Windows keyboard Ctrl+Alt). On the Mac, hold Shift and push the pointer against the left or right edge to go to that PC; in Windows, hold Shift and push against the bottom or outer edge to return to the Mac, or the inner edge to go to the other PC. Pressing Esc three times within a second also returns to the Mac. In Berth on Windows, enter this Mac's address and the code, then turn on \"Use the Mac's keyboard and mouse\". The connection is encrypted and the code never crosses the network. Three-finger gestures and the volume and brightness keys stay on the Mac."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            if settings.remoteBridgeEnabled {
                Section {
                    if settings.connectedRemotes.isEmpty && settings.blockedRemotes.isEmpty {
                        Text(tx("Bağlı Windows yok", "No Windows connected")).foregroundStyle(.secondary)
                    }
                    ForEach(settings.connectedRemotes, id: \.self) { name in
                        LabeledContent {
                            HStack(spacing: 8) {
                                TextField("", text: settings.sessionAlias(for: name), prompt: Text(tx("Windows App oturum adı", "Windows App session name")))
                                    .labelsHidden()
                                    .frame(width: 190)
                                    .help(tx("Windows App'teki oturum başlığı bu bilgisayarın adını taşımıyorsa buraya yazın.", "If the session title in Windows App doesn't include this PC's name, enter it here."))
                                Button(tx("Bağlantıyı kes", "Disconnect")) { settings.disconnectRemote(name) }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Circle().fill(.green).frame(width: 7, height: 7)
                                Text(name)
                            }
                        }
                    }
                    ForEach(settings.blockedRemotes, id: \.self) { name in
                        LabeledContent {
                            Button(tx("İzin ver", "Allow")) { settings.allowRemote(name) }
                        } label: {
                            HStack(spacing: 8) {
                                Circle().fill(.secondary).frame(width: 7, height: 7)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(name)
                                    Text(tx("Bağlantısı kesildi", "Disconnected")).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    Text(tx("Bağlı bilgisayarlar", "Connected PCs"))
                } footer: {
                    Text(tx("Hareket, Windows App'te öndeki oturumun başlığı bilgisayarın adını ya da yanına yazılan oturum adını taşıyorsa o bilgisayara gider. Bağlantısı kesilen bilgisayar, izin verilene kadar yeniden bağlanamaz; kodu yenilemek tüm bilgisayarların bağlantısını keser.", "The gesture goes to a PC when the title of the session in front in Windows App includes the PC's name or the session name entered next to it. A disconnected PC can't reconnect until you allow it again; renewing the code disconnects every PC."))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

        }
        .formStyle(.grouped)
    }
}

/// Değeri panoya kopyalayan küçük simge; kopyalanınca kısa süre onay işareti gösterir.
private struct CopyButton: View {
    let value: String
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .foregroundStyle(copied ? Color.green : Color.secondary)
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(tx("Kopyala", "Copy"))
        .accessibilityLabel(tx("Kopyala", "Copy"))
    }
}

private struct UsageTab: View {
    @ObservedObject var settings: AppSettings
    @AppStorage("language") private var language = L10n.Language.automatic.rawValue
    @State private var languageAtLaunch = UserDefaults.standard.integer(forKey: "language")

    /// Uygulamanın yeni bir kopyasını açıp bu kopyayı kapatır.
    static func relaunch() {
        let url = Bundle.main.bundleURL
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.6; /usr/bin/open \"$0\"", url.path]
        try? task.run()
        NSApp.terminate(nil)
    }

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–" }

    var body: some View {
        Form {
            Section {
                Picker(tx("Dil", "Language"), selection: $language) {
                    Text(tx("Sistem dili", "System language")).tag(L10n.Language.automatic.rawValue)
                    Text("Türkçe").tag(L10n.Language.turkish.rawValue)
                    Text("English").tag(L10n.Language.english.rawValue)
                }
                if language != languageAtLaunch {
                    HStack {
                        Text(tx("Yeni dil Berth yeniden başlatılınca geçerli olur.", "The new language takes effect after Berth restarts."))
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button(tx("Şimdi yeniden başlat", "Restart now")) { Self.relaunch() }
                    }
                }
            }
            Section {
                Toggle(tx("Pencerelerin gerçek görüntüsünü göster", "Show live window previews"), isOn: $settings.windowPreviewsEnabled)
                Text(settings.windowPreviewsEnabled
                     ? tx("Ekran Kaydı izni gerekir. Görüntüler yalnızca sahne ya da Dock önizlemesi açılınca alınır; macOS bu sırada kayıt göstergesini gösterebilir.", "Needs Screen Recording access. Images are captured only while the scene or a Dock preview is open; macOS may show its recording indicator then.")
                     : tx("Hiç ekran yakalaması yapılmaz; izin daha önce verilmiş olsa bile kullanılmaz. Pencereler simge ve başlıkla gösterilir. Başka masaüstündeki pencerelerin başlığı görünmeyebilir.", "Nothing on screen is captured, even if access was granted before. Windows are shown with their icon and title. Titles of windows on other desktops may not be available."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text(tx("Pencere önizlemeleri", "Window previews"))
            }
            Section(tx("Sahne", "Scene")) {
                Toggle(tx("Aşağı kaydırınca diğer uygulamaların pencerelerini göster", "Show other apps' windows when scrolling down"), isOn: $settings.otherAppsScrollEnabled)
                Text(tx("Sabit olmayan uygulamalar sahnenin altında kendi hücreleri ve önizlemeleriyle listelenir. Kapalıyken yalnızca alt sıradaki çipler görünür.", "Apps you haven't pinned are listed below the scene with their own cells and previews. When off, only the row of chips at the bottom is shown."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle(tx("Yalnızca bulunulan ekranın pencerelerini göster", "Show only the current display's windows"), isOn: $settings.sceneCurrentDisplayOnly)
                Text(tx("Birden çok ekranda sahne, arama ve Dock önizlemesi imlecin olduğu ekrandaki pencereleri gösterir (o ekranın bütün masaüstleri ve tam ekranları).", "With several displays, the scene, search and Dock previews show the windows on the display the pointer is on (all of that display's desktops and full-screen spaces)."))
                    .font(.callout).foregroundStyle(.secondary)
            } header: {
                Text(tx("Ekranlar", "Displays"))
            }
            Section {
                Toggle(tx("Her ekranda Berth'in Dock'unu göster", "Show Berth's Dock on every display"), isOn: $settings.berthDockEnabled)
                if settings.berthDockEnabled {
                    Toggle(tx("macOS'un Dock'unu gizle", "Hide the macOS Dock"), isOn: $settings.berthDockHidesSystem)
                    ForEach(NSScreen.screens, id: \.displayID) { screen in
                        let key = ScreenDocks.key(for: screen)
                        LabeledContent(screen.localizedName) {
                            HStack(spacing: 10) {
                                Picker("", selection: settings.berthDockEdge(key)) {
                                    Text(tx("Altta", "Bottom")).tag("bottom")
                                    Text(tx("Solda", "Left")).tag("left")
                                    Text(tx("Sağda", "Right")).tag("right")
                                }
                                .labelsHidden()
                                .frame(width: 110)
                                .disabled(!settings.berthDockShown(key).wrappedValue)
                                Toggle("", isOn: settings.berthDockShown(key)).labelsHidden()
                            }
                        }
                    }
                }
            } header: {
                Text(tx("Berth Dock'u", "Berth's Dock"))
            } footer: {
                Text(tx("Her ekran kendi Dock'unu alır: Dock'a sabitlediğiniz uygulamalar ana ekranda hep durur, öbür ekranlarda yalnızca o ekranda penceresi olan uygulamalar görünür; nokta o ekranda pencere olduğunu gösterir. Tıklayınca pencere yoksa uygulama açılır, bir pencere varsa öne gelir, birden çoksa önizleme açılır. Tam ekranda kenara gelince açılır. macOS'un Dock'u gizlenirken Dock bir kez yeniden başlar; Berth kapanınca geri gelir. Sabitleme ve sıra macOS'un Dock'undan okunur. Büyütülen pencerenin kenarı Dock'un altında kalabilir.",
                        "Each display gets its own Dock: apps you keep in the Dock always appear on the main display, while other displays list only apps that have a window there; the dot means there's a window on that display. Clicking opens the app if it has no window there, brings the window forward if there's one, or opens the previews if there are several. In full screen it opens at the edge. Hiding the macOS Dock restarts it once; it comes back when Berth quits. Pinned apps and their order come from the macOS Dock. A zoomed window's edge may sit under the Dock."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Dock") {
                Toggle(tx("Dock simgesinin üstüne gelince pencereleri göster", "Show windows when hovering a Dock icon"), isOn: $settings.dockPreviewsEnabled)
                Text(tx("Uygulamanın tüm masaüstlerindeki pencereleri simgenin yanında önizlenir.", "The app's windows on every desktop are previewed next to the icon."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Toggle(tx("Önizleme açıkken Dock gizlenmesin", "Keep the Dock visible while a preview is open"), isOn: $settings.keepDockOpenDuringPreview)
                    .disabled(!settings.dockPreviewsEnabled)
                Text(tx("Dock otomatik gizliyse önizlemeye geçince de açık kalır. Bunun için macOS'un otomatik gizleme ayarı önizleme süresince kapatılıp sonra geri açılır.", "If the Dock hides automatically, it stays visible while you move into the preview. To do this, macOS's auto-hide setting is turned off for the preview and turned back on afterwards."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Toggle(tx("Tam ekranda kenara değince Dock şeridini aç", "Show a Dock strip at the screen edge in full screen"), isOn: $settings.fullScreenDockEnabled)
                    .disabled(!settings.dockPreviewsEnabled)
                Text(tx("macOS tam ekranda Dock'u her zaman açmıyor. Şerit, Dock'un olduğu kenarda aynı uygulamaları gösterir.", "macOS doesn't always show the Dock in full screen. The strip shows the same apps on the Dock's edge."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Toggle(tx("Windows App tam ekrandayken Dock'u göster", "Show the Dock while Windows App is in full screen"), isOn: $settings.fullScreenDockInWindowsApp)
                Text(tx("Kapalıyken Windows App tam ekrandayken ne Berth'ün şeridi ne macOS'un Dock'u açılır: imleç Dock'un kenarından bir nokta içeride tutulur, kenar Windows'ta kalır. Windows'ta görev çubuğu aynı kenarda ve otomatik gizliyse oradan açılmayabilir.", "When off, neither Berth's strip nor the macOS Dock opens while Windows App is in full screen: the pointer is kept a point away from the Dock's edge, so the edge stays with Windows. If the Windows taskbar hides automatically on the same edge, it may not open from there."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Toggle(tx("Windows App tam ekrandayken menü çubuğunu göster", "Show the menu bar while Windows App is in full screen"), isOn: $settings.fullScreenMenuBarInWindowsApp)
                Text(tx("Kapalıyken imleç üst kenara değince macOS'un menü çubuğu ve Windows App'in başlığı inmez; imleç üst kenardan birkaç nokta aşağıda tutulur. Köşeler serbesttir, sıcak köşe çalışır. Menü çubuğuna ihtiyaç olursa Windows App'i tam ekrandan çıkarmak yeter.", "When off, the macOS menu bar and Windows App's title don't slide down when the pointer reaches the top edge; the pointer is kept a few points below it. Corners stay free, so hot corners still work. If you need the menu bar, take Windows App out of full screen."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle(tx("Monitör bağlıyken kapak kapansa da uyuma", "Stay awake with the lid closed while a display is connected"), isOn: $settings.clamshellSleepEnabled)
                if settings.clamshellSleepEnabled {
                    Toggle(tx("Monitör bağlı değilken de uyuma", "Stay awake without a display too"), isOn: $settings.clamshellWithoutDisplay)
                    if settings.clamshellWithoutDisplay {
                        Picker(tx("Monitörsüz kapak kapalıyken", "Lid closed without a display"), selection: $settings.clamshellLidTimeout) {
                            Text(tx("Hiç uyuma", "Never sleep")).tag(0)
                            ForEach([5, 15, 30, 60, 120], id: \.self) { minutes in
                                Text(tx("\(minutes) dk sonra uyu", "Sleep after \(minutes) min")).tag(minutes)
                            }
                        }
                    }
                    HStack {
                        Text(tx("Uyku kapalıyken Apple menüsündeki Uyu çalışmaz; Berth menüsündeki “Şimdi uyut”u kullanın.", "While sleep is held off, Sleep in the Apple menu doesn't work; use “Sleep Now” in the Berth menu."))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(tx("Şimdi uyut", "Sleep Now")) { settings.onClamshellSleepNow?() }
                    }
                    switch settings.clamshellHelperState {
                    case .enabled:
                        Label(settings.clamshellHolding
                              ? tx("Etkin: Mac uyumuyor.", "Active: the Mac stays awake.")
                              : tx("Hazır: harici monitör bağlanınca etkinleşir.", "Ready: turns on when a display is connected."),
                              systemImage: settings.clamshellHolding ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(settings.clamshellHolding ? .green : .secondary)
                    case .requiresApproval, .notRegistered:
                        HStack {
                            Text(tx("Berth'ün uyku yardımcısına Giriş Öğeleri'nde izin verin (bir kez).", "Allow Berth's sleep helper in Login Items (once)."))
                                .foregroundStyle(.orange)
                            Spacer()
                            Button(tx("İzin ver", "Allow")) { settings.onClamshellApproval?() }
                        }
                    case .unavailable:
                        Text(tx("Uyku yardımcısı bulunamadı; Berth'ü yeniden kurun.", "The sleep helper wasn't found; reinstall Berth."))
                            .foregroundStyle(.orange)
                    }
                }
                Text(tx("macOS kapak kapalı çalışmaya yalnızca şarj takılıyken izin veriyor; pildeyken kapak kapanınca Mac uyuyor, monitör kararıyor. Açıkken harici monitör bağlı olduğu sürece Mac uyumaz: kapak kapanınca dahili ekran söner, monitör çalışır. Monitör çıkarılınca, pil %10'un altına düşünce ya da Berth kapanınca uyku hemen geri gelir. Monitör bağlıyken Mac kendiliğinden ya da Apple menüsünden uyumaz; ekran yine kararır. “Monitör bağlı değilken de” açıksa Mac monitör olmadan da, kapak kapalıyken de uyumaz; çantada çalışmaya devam etmesini istemiyorsanız Berth menüsündeki “Şimdi uyut”u kullanın ya da kapak için bir süre seçin. Yönetici yetkisi gerektirdiği için küçük bir yardımcı kullanılır. Olaylar ~/Library/Logs/Berth/sleep.log dosyasına yazılır.",
                        "macOS only lets a Mac run with the lid closed while it's charging; on battery, closing the lid puts it to sleep and the display goes dark. When this is on, the Mac doesn't sleep while a display is connected: closing the lid turns off the built-in screen and the display keeps working. Sleep comes back as soon as the display is unplugged, the battery drops below 10% or Berth quits. While a display is connected the Mac doesn't sleep on its own or from the Apple menu; the screen still turns off. With “without a display too” on, the Mac doesn't sleep without a display either, even with the lid closed; if you don't want it to keep running in a bag, use “Sleep Now” in the Berth menu or pick a time for the lid. It needs administrator rights, so a small helper does it. Events are written to ~/Library/Logs/Berth/sleep.log."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text(tx("Kapak ve uyku", "Lid and sleep"))
            }
            Section(tx("Başlangıç", "Startup")) {
                Toggle(tx("Oturum açıldığında başlat", "Open at login"), isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.setLaunchAtLogin($0) }
                ))
                if let error = settings.launchAtLoginError {
                    Text(error).font(.callout).foregroundStyle(.red)
                }
            }
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Berth").font(.headline)
                        Text(tx("Sürüm \(Self.version) · Masaüstleri ve pencereler için sabit yerleşimli sahne",
                                 "Version \(Self.version) · A fixed-layout overview of your desktops and windows"))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Kenar geçişi için basılı tutulacak niteleme tuşları: kaydederken tuşlara basılıp bırakılır.
private struct EdgeHoldRecorder: View {
    @Binding var hold: EdgeSwitch.HoldKeys
    @State private var recording = false
    @State private var captured = EdgeSwitch.HoldKeys()
    @State private var monitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(tx("Basılı tutulacak tuş", "Key to hold")) {
                HStack(spacing: 8) {
                    Text(recording ? (captured.isEmpty ? tx("Tuşlara basın…", "Press the keys…") : captured.display)
                                   : (hold.isEmpty ? tx("Yok", "None") : hold.display))
                        .foregroundStyle(recording || hold.isEmpty ? .secondary : .primary)
                    Button(recording ? tx("Vazgeç", "Cancel") : tx("Kaydet", "Record")) { recording ? stop() : start() }
                    if !hold.isEmpty, !recording {
                        Button(tx("Kaldır", "Remove")) { hold = [] }
                    }
                }
            }
            Text(hold.isEmpty
                 ? tx("Tuş seçilmezse kenara değmek yeter. Bir tuş seçilirse yalnızca o tuş basılıyken geçilir (⌃, ⌥, ⇧, ⌘, fn ya da birlikte).",
                      "With no key, touching the edge is enough. With a key, you switch only while holding it (⌃, ⌥, ⇧, ⌘, fn or a combination).")
                 : tx("\(hold.display) basılıyken imleci kenara dayayın; tuşa kenarda beklerken basmak da geçirir.",
                      "Hold \(hold.display) and push the pointer against the edge; pressing it while waiting at the edge works too."))
                .font(.callout).foregroundStyle(.secondary)
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        captured = []
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { event in
            if event.type == .keyDown {
                if Int(event.keyCode) == kVK_Escape { stop() }
                return nil
            }
            let now = EdgeSwitchMonitor.pressedKeys
            if now.isEmpty {
                // Tümü bırakılınca o ana kadar birlikte basılanlar kaydedilir.
                if !captured.isEmpty { hold = captured }
                stop()
            } else {
                captured.formUnion(now)
            }
            return event
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// Klavyelerin niteleme tuşları için hazır ayarlar. macOS'un kendi ayarına yazılır (Niteleme Tuşları).
private struct KeyboardSections: View {
    @State private var keyboards: [KeyboardModifiers.Keyboard] = []
    @State private var mappings: [String: Set<ModifierPair>] = [:]
    @State private var media: Set<String> = []
    @State private var mediaInWindowsApp = KeyboardModifiers.Media.inWindowsApp

    var body: some View {
        Section {
            if keyboards.isEmpty {
                Text(tx("Bağlı klavye bulunamadı.", "No keyboard found.")).font(.callout).foregroundStyle(.secondary)
            }
            ForEach(keyboards) { keyboard in
                let preset = keyboard.builtIn ? ModifierPreset.macWindowsLike : ModifierPreset.windowsKeyboard
                let current = mappings[keyboard.id] ?? []
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(isOn: Binding(get: { current == preset }, set: { on in
                        KeyboardModifiers.setMapping(on ? preset : [], for: keyboard)
                        reload()
                    })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(keyboard.name)
                            Text(keyboard.builtIn
                                 ? tx("Windows'a yakın: Kontrol → Dünya, Komut → Kontrol, Dünya → Komut. Boşluğun yanındaki tuş Ctrl gibi çalışır.",
                                      "Windows-like: Control → Globe, Command → Control, Globe → Command. The key next to the space bar works like Ctrl.")
                                 : tx("Windows klavyesi: Ctrl → ⌘, Windows → ⌥, Alt → ⌃. Alt sıra Windows'taki gibi çalışır.",
                                      "Windows keyboard: Ctrl → ⌘, Windows → ⌥, Alt → ⌃. The bottom row works as it does on Windows."))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    if !current.isEmpty, current != preset {
                        Text(tx("Bu klavyede Sistem Ayarları'nda başka bir eşleme var; açmak onun yerine geçer.",
                                "This keyboard has a different mapping in System Settings; turning this on replaces it."))
                            .font(.callout).foregroundStyle(.orange)
                    }
                    if !keyboard.builtIn, MediaKeys.isSupported(vendor: keyboard.vendor, product: keyboard.product) {
                        Toggle(isOn: Binding(get: { media.contains(keyboard.id) }, set: { on in
                            KeyboardModifiers.Media.setEnabled(on, for: keyboard)
                            reload()
                        })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tx("Medya tuşları fn'siz", "Media keys without fn"))
                                Text(tx("Tuşların üstündeki medya işlevleri (sessiz, ses azalt, ses aç, oynat/duraklat) fn'ye basmadan çalışır; F tuşu için fn ile basın. Diğer tuşlar değişmez.",
                                        "The media functions printed on the keys (mute, volume down, volume up, play/pause) work without fn; hold fn for the F key. Other keys don't change."))
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.leading, 16)
                    }
                }
            }
            if keyboards.contains(where: { !$0.builtIn && media.contains($0.id) }) {
                Toggle(isOn: Binding(get: { mediaInWindowsApp }, set: { on in
                    KeyboardModifiers.Media.inWindowsApp = on
                    mediaInWindowsApp = on
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tx("Windows App öndeyken de medya tuşları fn'siz", "Media keys without fn in Windows App too"))
                        Text(tx("Kapalıyken uzak masaüstünde F tuşları fn'siz F tuşu olarak gider (SQL Server Management Studio'da F5 gibi); ses için fn ile basın.",
                                "When off, F keys reach the remote desktop as F keys without fn (like F5 in SQL Server Management Studio); hold fn for volume."))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text(tx("Klavye", "Keyboard"))
        } footer: {
            HStack(alignment: .firstTextBaseline) {
                Text(tx("macOS'un Niteleme Tuşları ayarına yazılır; Sistem Ayarları'nda da görünür ve Berth kapalıyken de geçerlidir. Kapatmak o klavyeyi macOS'un saptanmışına döndürür. Windows App öndeyken harici klavyelerin eşlemesi Windows bağlantısı sayfasından kaldırılabilir.",
                        "Written to macOS's Modifier Keys setting; it shows in System Settings and stays in effect without Berth. Turning it off returns that keyboard to macOS's defaults. External keyboard mappings can be lifted while Windows App is in front on the Windows connection page."))
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(tx("Niteleme Tuşları", "Modifier Keys")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") { NSWorkspace.shared.open(url) }
                }
            }
        }
        .onAppear(perform: reload)
    }

    private func reload() {
        keyboards = KeyboardModifiers.connected()
        mappings = Dictionary(uniqueKeysWithValues: keyboards.map { ($0.id, KeyboardModifiers.mapping(for: $0)) })
        media = Set(keyboards.filter(KeyboardModifiers.Media.isEnabled).map(\.id))
    }
}

/// 3 ve 4 parmakla dikey kaydırmanın işleri. macOS'un kendi hareket ayarı da tabloya göre yazılır.
private struct TrackpadTab: View {
    @ObservedObject var settings: AppSettings

    static func gestureName(fingers: Int, direction: SwipeDirection) -> String {
        direction == .up ? tx("\(fingers) parmak yukarı", "\(fingers) fingers up") : tx("\(fingers) parmak aşağı", "\(fingers) fingers down")
    }

    var body: some View {
        Form {
            Section {
                Text(tx("Trackpad'de üç ya da dört parmakla yukarı ve aşağı kaydırmanın ne yapacağını seçin. macOS'un kendi hareketi de bu tabloya göre ayarlanır; Sistem Ayarları her hareket için tek parmak sayısı gösterebildiğinden orada eksik görünebilir, geçerli olan bu tablodur.",
                        "Choose what swiping up and down with three or four fingers does. macOS's own gesture setting is updated to match; System Settings can show only one finger count per gesture, so it may look incomplete there, but this table is what applies."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(TrackpadGestureMap.fingerCounts, id: \.self) { fingers in
                Section(tx("\(fingers) parmak", "\(fingers) fingers")) {
                    ForEach(SwipeDirection.allCases, id: \.self) { direction in
                        Picker(direction == .up ? tx("Yukarı kaydırma", "Swipe up") : tx("Aşağı kaydırma", "Swipe down"), selection: Binding(
                            get: { settings.trackpadGestures[fingers, direction] },
                            set: { settings.setGesture($0, fingers: fingers, direction: direction) })) {
                            ForEach(GestureAction.allCases, id: \.self) { action in
                                Text(action.label).tag(action)
                            }
                        }
                    }
                    if fingers == 3, SystemTrackpad.threeFingerDrag {
                        HStack(alignment: .firstTextBaseline) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text(tx("Üç parmakla sürükleme açık: macOS üç parmak kaydırmalarını kullanmaz, Berth yine tanır ama sürüklerken de tetiklenebilir.",
                                    "Three-finger drag is on: macOS doesn't use three-finger swipes; Berth still recognizes them, but they may also fire while dragging."))
                                .font(.callout)
                        }
                    }
                }
            }
            Section {
                Text(tx("Mission Control ve App Exposé macOS'un hareketi açıksa parmağı izleyen kendi animasyonuyla açılır; değilse Berth açar. Sahne açıkken aşağı kaydırma sahneyi kapatır. Berth kapalıyken Berth sahnesi seçilen hareket macOS'un kendi işini yapar (yukarı Mission Control, aşağı App Exposé). Windows App oturumundayken (Windows bağlantısı) sahne ve uygulama pencereleri o bilgisayarda açılır.",
                        "Mission Control and App Exposé open with macOS's own finger-tracking animation when macOS's gesture is on; otherwise Berth opens them. While the scene is open, swiping down closes it. When Berth isn't running, the gesture set to Berth scene does macOS's own action (up: Mission Control, down: App Exposé). In a Windows App session (Windows connection), the scene and app windows open on that PC."))
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button(tx("Sistem Ayarları'nda Trackpad", "Trackpad in System Settings")) { SystemTrackpad.openTrackpadSettings() }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { settings.refreshSystemGestures() }
    }
}

/// Harici fare: ivmesiz, her fareye kendi hız kademesi (`MouseTuner`).
private struct MouseTab: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle(tx("Harici farelerde ivmeyi kapat, hızı Berth ayarlasın", "Turn off acceleration for external mice and let Berth set the speed"),
                       isOn: Binding(get: { settings.mouseTuneEnabled }, set: { enabled in
                           // İlk açılışta tek fare varsa onun ayarı da açılsın.
                           if enabled, settings.mouseProfiles.isEmpty, settings.connectedMice.count == 1 {
                               settings.mouseProfiles[settings.connectedMice[0]] = .suggested
                           }
                           settings.mouseTuneEnabled = enabled
                       }))
                Text(tx("macOS'un ivmesi kapanır: imleç fareyle aynı oranda, her hızda aynı mesafeye gider. Hız 1–20 kademe, 20 en hızlı. Her farenin kademesi ayrı saklanır; trackpad etkilenmez.",
                        "macOS's acceleration is turned off: the pointer moves in proportion to the mouse, the same distance at any speed. Speed has 1–20 steps, 20 is the fastest. Each mouse keeps its own step; the trackpad isn't affected."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if mice.isEmpty {
                Section {
                    Text(tx("Bağlı harici fare yok. Bir fare bağlanınca burada görünür.", "No external mouse connected. A mouse shows up here when it connects."))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            ForEach(mice, id: \.self) { name in
                MouseProfileSection(settings: settings, name: name)
            }
            Section(tx("Fare tekerleği", "Mouse wheel")) {
                Toggle(tx("Tekerleği Windows gibi kaydır", "Scroll the wheel like Windows"), isOn: $settings.scrollWheelEnabled)
                Stepper(value: $settings.scrollLines, in: ScrollWheel.lineRange) {
                    Text(tx("Çentik başına \(settings.scrollLines) satır", "\(settings.scrollLines) lines per notch"))
                }
                .disabled(!settings.scrollWheelEnabled)
                Text(tx("macOS tekerleğe ivme uygular: yavaş çevrilen çentik çok az kaydırır, hızlı çevirdikçe artar. Açıkken her çentik Windows'taki gibi sabit sayıda satır kaydırır (Windows'un varsayılanı 3), yumuşak akar; tekerleği hızlı çevirdikçe çentik başına mesafe 4 katına kadar büyür. Tüm harici farelerde geçerli; trackpad ve Magic Mouse değişmez. Windows App öndeyken tekerleğe dokunulmaz. Erişilebilirlik izni gerekir.",
                        "macOS accelerates the wheel: a slowly turned notch scrolls very little, more the faster you turn. When on, every notch scrolls a fixed number of lines as on Windows (Windows' default is 3) and glides smoothly; spinning the wheel faster makes each notch go up to 4 times further. Applies to all external mice; the trackpad and Magic Mouse are unchanged. The wheel is left alone while Windows App is in front. Needs Accessibility access."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section(tx("Kenar geçişi", "Edge switching")) {
                Toggle(tx("İmleç sol ya da sağ kenara değince masaüstünü değiştir", "Switch desktops when the pointer hits the left or right edge"),
                       isOn: $settings.edgeSwitchEnabled)
                Picker(tx("Kenarın etkin bölümü", "Active part of the edge"), selection: $settings.edgeSwitchBand) {
                    ForEach(EdgeSwitch.bandChoices, id: \.self) { ratio in
                        Text(ratio >= 1 ? tx("Tamamı", "All of it") : tx("Ortadaki %\(Int(ratio * 100))", "Middle \(Int(ratio * 100))%")).tag(ratio)
                    }
                }
                .disabled(!settings.edgeSwitchEnabled)
                EdgeHoldRecorder(hold: $settings.edgeSwitchHold)
                    .disabled(!settings.edgeSwitchEnabled)
                Text(tx("İmleç ekranın sol kenarına değince bir masaüstü sola, sağ kenarına değince sağa geçilir. Yalnızca dış kenarlar: yanında başka ekran olan kenar sayılmaz. Fare düğmesi basılıyken (pencere sürüklerken, boyutlandırırken) ve sahne açıkken tetiklenmez; yeniden geçmek için imleci kenardan biraz ayırın. Fare ve trackpad için geçerli, Erişilebilirlik izni gerekir.",
                        "When the pointer touches the left edge of the screen you move one desktop left; the right edge, one desktop right. Outer edges only: an edge next to another display doesn't count. Not triggered while a mouse button is held (dragging or resizing a window) or while the scene is open; move the pointer off the edge to switch again. Works with mouse and trackpad; needs Accessibility access."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            KeyboardSections()
        }
        .formStyle(.grouped)
    }

    /// Bağlı fareler, ardından ayarı kayıtlı ama bağlı olmayanlar.
    private var mice: [String] {
        settings.connectedMice + settings.mouseProfiles.keys.filter { !settings.connectedMice.contains($0) }.sorted()
    }
}

private struct MouseProfileSection: View {
    @ObservedObject var settings: AppSettings
    let name: String
    // Kaydırıcı sürüklenirken her adımda yazılmasın: bırakınca uygulanır.
    @State private var step = 20.0

    private var profile: MouseProfile? { settings.mouseProfiles[name] }
    private var active: Bool { settings.mouseTuneEnabled && profile?.enabled == true }
    private var connected: Bool { settings.connectedMice.contains(name) }

    var body: some View {
        Section {
            Toggle(tx("Bu farede Berth hızını kullan", "Use Berth's speed for this mouse"), isOn: Binding(
                get: { profile?.enabled == true },
                set: { enabled in update { $0.enabled = enabled } }))
                .disabled(!settings.mouseTuneEnabled)
            if let status = settings.mouseStatuses[name] {
                Text(status.text).font(.callout)
                    .foregroundStyle(status == .applied ? Color.accentColor : .secondary)
            }
            LabeledContent(tx("Hız", "Speed")) {
                HStack {
                    Slider(value: $step, in: 1...20, step: 1) { editing in
                        if !editing { update { $0.windowsStep = Int(step) } }
                    }
                    Text("\(Int(step))")
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, alignment: .trailing)
                }
            }
            .disabled(!active)
            HStack {
                Button(tx("En yüksek (20)", "Highest (20)")) { update { $0.windowsStep = 20 } }
                    .disabled(!active)
                Spacer()
                if !connected {
                    Button(tx("Bu fareyi unut", "Forget this mouse"), role: .destructive) { settings.mouseProfiles[name] = nil }
                }
            }
        } header: {
            Text(connected ? name : tx("\(name) (bağlı değil)", "\(name) (not connected)"))
        } footer: {
            Text(tx("Windows'taki fare hızı kaydırıcısı gibi 1–20; 20 en yüksek.", "1–20 like the mouse speed slider on Windows; 20 is the highest."))
                .font(.callout).foregroundStyle(.secondary)
        }
        .onAppear(perform: load)
        .onChange(of: profile) { _, _ in load() }
    }

    private func load() {
        step = Double((profile ?? MouseProfile()).windowsStep)
    }

    private func update(_ change: (inout MouseProfile) -> Void) {
        var next = profile ?? MouseProfile(enabled: false)
        change(&next)
        settings.mouseProfiles[name] = next
    }
}

/// macOS'un trackpad hareketi ve Sıcak Köşe ayarları. Hareket ayarı yalnızca kullanıcı Berth'ün
/// Trackpad sayfasında bir hücreyi değiştirince yazılır.
enum SystemTrackpad {
    private static let trackpadDomains = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]
    private static let verticalKeys = [3: "TrackpadThreeFingerVertSwipeGesture", 4: "TrackpadFourFingerVertSwipeGesture"]
    /// Sistem Ayarları aynı değeri bu bilgisayara özel genel alanda da tutuyor.
    private static let hostVerticalKeys = [3: "com.apple.trackpad.threeFingerVertSwipeGesture", 4: "com.apple.trackpad.fourFingerVertSwipeGesture"]
    private static let dock = "com.apple.dock" as CFString

    static var gestures: SystemGestures {
        let domain = trackpadDomains[0] as CFString
        var vertical: [Int: Bool] = [:]
        for (fingers, key) in verticalKeys {
            let value = (CFPreferencesCopyAppValue(key as CFString, domain) as? Int)
                ?? (CFPreferencesCopyValue(hostVerticalKeys[fingers]! as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) as? Int)
            vertical[fingers] = value == 2
        }
        func dockFlag(_ key: String) -> Bool { CFPreferencesCopyAppValue(key as CFString, dock) as? Bool ?? true }
        return SystemGestures(vertical: vertical, missionControl: dockFlag("showMissionControlGestureEnabled"),
                              appExpose: dockFlag("showAppExposeGestureEnabled"))
    }

    /// Üç parmakla sürükleme açıksa macOS üç parmak kaydırmalarını kullanmaz (Erişilebilirlik ayarı).
    static var threeFingerDrag: Bool {
        trackpadDomains.contains { CFPreferencesCopyAppValue("TrackpadThreeFingerDrag" as CFString, $0 as CFString) as? Bool == true }
    }

    static func write(_ gestures: SystemGestures) {
        for name in trackpadDomains {
            let domain = name as CFString
            for (fingers, key) in verticalKeys {
                CFPreferencesSetAppValue(key as CFString, (gestures.vertical[fingers] == true ? 2 : 0) as CFNumber, domain)
            }
            CFPreferencesAppSynchronize(domain)
        }
        for (fingers, key) in hostVerticalKeys {
            CFPreferencesSetValue(key as CFString, (gestures.vertical[fingers] == true ? 2 : 0) as CFNumber,
                                  kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        }
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        CFPreferencesSetAppValue("showMissionControlGestureEnabled" as CFString, gestures.missionControl as CFBoolean, dock)
        CFPreferencesSetAppValue("showAppExposeGestureEnabled" as CFString, gestures.appExpose as CFBoolean, dock)
        CFPreferencesAppSynchronize(dock)
    }

    static func openTrackpadSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openHotCornerSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Düzenler

private struct LayoutsTab: View {
    @ObservedObject var layouts: WorkspaceLayoutStore
    let actions: LayoutActions
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                if layouts.layouts.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "square.grid.3x2").font(.system(size: 28)).foregroundStyle(.tertiary)
                        Text(tx("Henüz kayıtlı düzen yok", "No saved layouts yet")).font(.headline)
                        Text(tx("\"Şimdiki düzeni kaydet\" pencerelerin yerini saklar; sonra buradan, menü çubuğundan ya da kendi kısayoluyla yüklersin.", "\"Save current layout\" stores where your windows are; restore it here, from the menu bar or with its own shortcut."))
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                } else {
                    ForEach(layouts.layouts, id: \.name) { layout in
                        LayoutRow(layout: layout, layouts: layouts, actions: actions, message: $message)
                    }
                }
            } header: {
                HStack(alignment: .bottom) {
                    Text(tx("Pencerelerin yeri, boyutu ve küçültülme durumu. Yüklerken kapalı uygulamalar açılır. Başka alandaki ve tam ekran pencereler kaydedilmez.", "Each window's position, size and minimized state. Restoring launches apps that are closed. Windows on other spaces and in full screen aren't saved."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 16)
                    Button(tx("Şimdiki düzeni kaydet", "Save current layout")) { actions.saveCurrent() }
                        .buttonStyle(.borderedProminent)
                }
                .textCase(nil)
            } footer: {
                if let message {
                    Text(message).font(.callout).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct LayoutRow: View {
    let layout: WorkspaceLayout
    @ObservedObject var layouts: WorkspaceLayoutStore
    let actions: LayoutActions
    @Binding var message: String?
    @State private var name = ""
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                TextField(tx("Ad", "Name"), text: $name)
                    .textFieldStyle(.plain)
                    .font(.body.weight(.medium))
                    .onSubmit {
                        if !layouts.rename(layout.name, to: name) {
                            name = layout.name
                            message = tx("Bu ad boş ya da başka bir düzende kullanılıyor.", "This name is empty or used by another layout.")
                        } else {
                            message = nil
                        }
                    }
                Text(tx("\(layout.windows.count) pencere · \(layout.savedAt.formatted(date: .abbreviated, time: .shortened))", "\(layout.windows.count) windows · \(layout.savedAt.formatted(date: .abbreviated, time: .shortened))"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(recording ? tx("Kısayola basın…", "Press a shortcut…") : (layout.hotKey?.display ?? tx("Kısayol ata", "Set shortcut"))) { toggleRecording() }
                .help(tx("Esc vazgeçer, ⌫ kısayolu kaldırır.", "Esc cancels, ⌫ removes the shortcut."))
            Button(tx("Yükle", "Restore")) { actions.restore(layout) }
            Button {
                layouts.remove(named: layout.name)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help(tx("Düzeni sil", "Delete layout"))
        }
        .onAppear { name = layout.name }
        .onDisappear { stopRecording() }
    }

    private func toggleRecording() {
        if recording { stopRecording(); return }
        message = nil
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            capture(event)
            return nil
        }
    }

    private func stopRecording() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func capture(_ event: NSEvent) {
        if Int(event.keyCode) == kVK_Escape { stopRecording(); return }
        if Int(event.keyCode) == kVK_Delete {
            layouts.setHotKey(nil, for: layout.name)
            stopRecording()
            return
        }
        let flags = event.modifierFlags
        let control = flags.contains(.control), option = flags.contains(.option)
        let shift = flags.contains(.shift), command = flags.contains(.command)
        guard ShortcutFormat.isAcceptable(control: control, option: option, shift: shift, command: command) else {
            message = tx("Kısayolda ⌃, ⌥ ya da ⌘ tuşlarından biri olmalı.", "A shortcut needs ⌃, ⌥ or ⌘.")
            return
        }
        var carbon = 0
        if control { carbon |= controlKey }
        if option { carbon |= optionKey }
        if shift { carbon |= shiftKey }
        if command { carbon |= cmdKey }
        let key = Int(event.keyCode) == kVK_Space
            ? "Space"
            : (event.charactersIgnoringModifiers ?? "").uppercased(with: Locale(identifier: "tr_TR"))
        let hotKey = WorkspaceLayout.HotKey(
            keyCode: UInt32(event.keyCode), modifiers: UInt32(carbon),
            display: ShortcutFormat.display(control: control, option: option, shift: shift, command: command, key: key)
        )
        stopRecording()
        if hotKey == layout.hotKey { return }
        guard actions.isHotKeyFree(hotKey) else {
            message = tx("\(hotKey.display) başka bir yerde kullanılıyor.", "\(hotKey.display) is already in use.")
            return
        }
        layouts.setHotKey(hotKey, for: layout.name)
    }
}

private struct ArrangementTab: View {
    @ObservedObject var store: ArrangementStore
    @State private var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tx("Sahnede yeri sabit olan uygulamalar; soldan sağa bu sırayla yerleşir. Boyut, hücrenin genişliğidir.", "Apps with a fixed place in the scene, laid out left to right in this order. Size is the cell width."))
                .font(.callout)
                .foregroundStyle(.secondary)

            PinStrip(store: store, selection: $selection)

            List(selection: $selection) {
                ForEach(store.arrangement.pinned, id: \.self) { id in
                    AppRow(id: id, store: store)
                }
                .onMove { source, destination in
                    store.update { $0.pinned.move(fromOffsets: source, toOffset: destination) }
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))

            HStack(spacing: 8) {
                Menu(tx("Uygulama ekle", "Add app")) {
                    ForEach(addableApps(), id: \.id) { app in
                        Button(app.name) {
                            store.update { $0.pin(app.id, windowCount: 1) }
                        }
                    }
                }
                .fixedSize()
                Spacer()
                Text(tx("Sıralamak için satırı sürükleyin.", "Drag a row to reorder."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 16)
    }

    private func addableApps() -> [(id: String, name: String)] {
        let pinned = Set(store.arrangement.pinned)
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            .compactMap { app -> (id: String, name: String)? in
                guard let id = app.bundleIdentifier, !pinned.contains(id) else { return nil }
                return (id, app.localizedName ?? id)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

/// Sahnedeki sıra ve genişlik: küçük 1, orta 2, büyük 3 birim. Tıklanan hücre listede seçilir.
private struct PinStrip: View {
    @ObservedObject var store: ArrangementStore
    @Binding var selection: String?

    var body: some View {
        GeometryReader { proxy in
            let ids = store.arrangement.pinned
            let units = ids.reduce(0) { $0 + weight(store.arrangement.size(of: $1)) }
            let gap: CGFloat = 6
            let unit = units > 0 ? (proxy.size.width - gap * CGFloat(max(ids.count - 1, 0))) / CGFloat(units) : 0
            HStack(spacing: gap) {
                ForEach(ids, id: \.self) { id in
                    let width = max(unit * CGFloat(weight(store.arrangement.size(of: id))), 0)
                    cell(id, showsName: width >= 64).frame(width: width)
                }
            }
            .overlay {
                if ids.isEmpty {
                    Text(tx("Henüz sabit uygulama yok. Sahnede bir uygulamaya sağ tıklayıp sabitleyebilir ya da aşağıdan ekleyebilirsin.", "No pinned apps yet. Right-click an app in the scene to pin it, or add one below."))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .frame(height: 64)
    }

    private func weight(_ size: SlotSize) -> Int {
        switch size {
        case .small: return 1
        case .medium: return 2
        case .large: return 3
        }
    }

    private func cell(_ id: String, showsName: Bool) -> some View {
        let on = selection == id
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        let name = url.map { InstalledApps.name(bundleURL: $0, fallback: FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")) } ?? id
        return Button {
            selection = id
        } label: {
            VStack(spacing: 4) {
                Image(nsImage: url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .application))
                    .resizable().frame(width: 24, height: 24)
                if showsName {
                    Text(name).font(.caption).lineLimit(1).foregroundStyle(on ? Color.white : Color.primary)
                }
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? Color.accentColor : Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(on ? Color.clear : Color.secondary.opacity(0.25)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
    }
}

private struct AppRow: View {
    let id: String
    @ObservedObject var store: ArrangementStore

    private var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }

    private var name: String {
        guard let url else { return id }
        let display = FileManager.default.displayName(atPath: url.path)
        return InstalledApps.name(bundleURL: url, fallback: display.hasSuffix(".app") ? String(display.dropLast(4)) : display)
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .application))
                .resizable()
                .frame(width: 20, height: 20)
            Text(name).lineLimit(1)
            Spacer()
            Picker(tx("Boyut", "Size"), selection: Binding(
                get: { store.arrangement.size(of: id) },
                set: { size in store.update { $0.sizes[id] = size } }
            )) {
                Text(tx("Küçük", "Small")).tag(SlotSize.small)
                Text(tx("Orta", "Medium")).tag(SlotSize.medium)
                Text(tx("Büyük", "Large")).tag(SlotSize.large)
            }
            .labelsHidden()
            .fixedSize()
            Button {
                store.update { $0.unpin(id) }
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help(tx("Sabitlemeyi kaldır", "Unpin"))
        }
    }
}

private struct PermissionsTab: View {
    @ObservedObject var settings: AppSettings
    @State private var screenRecording = Permissions.screenRecording
    @State private var accessibility = Permissions.accessibility
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                if settings.windowPreviewsEnabled {
                    row(tx("Ekran Kaydı", "Screen Recording"), detail: tx("Pencere önizlemeleri ve başlıkları", "Window previews and titles"), granted: screenRecording) {
                        Permissions.openScreenRecordingSettings()
                    }
                } else {
                    HStack {
                        Image(systemName: "minus.circle").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tx("Ekran Kaydı", "Screen Recording"))
                            Text(screenRecording
                                 ? tx("Gerekmiyor, önizlemeler kapalı. Daha önce verilen izni Sistem Ayarları'ndan kaldırabilirsiniz.", "Not needed, previews are off. You can remove access you granted earlier in System Settings.")
                                 : tx("Gerekmiyor, önizlemeler kapalı.", "Not needed, previews are off."))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                row(tx("Erişilebilirlik", "Accessibility"), detail: tx("Pencereye geçme, yaslama, kapatma, Dock önizlemesi", "Switching, snapping and closing windows, Dock previews"), granted: accessibility) {
                    Permissions.openAccessibilitySettings()
                }
            }
            Section(tx("Bu macOS sürümüyle uyumluluk", "Compatibility with this macOS version")) {
                ForEach(Compatibility.check()) { item in
                    HStack(alignment: .top) {
                        Image(systemName: item.works ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(item.works ? .green : .red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                            Text(item.works ? item.feature : tx("Çalışmıyor: \(item.feature)", "Not working: \(item.feature)"))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in
            screenRecording = Permissions.screenRecording
            accessibility = Permissions.accessibility
        }
    }

    private func row(_ title: String, detail: String, granted: Bool, open: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(granted ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted {
                Button(tx("Sistem Ayarları'nı Aç", "Open System Settings"), action: open)
            }
        }
    }
}

/// Kısayol kaydedici satırı: "Değiştir"e basınca bir sonraki tuş bileşimi alınır, Esc vazgeçer.
private struct ShortcutRecorderRow: View {
    let display: String
    let onSet: (Shortcut) -> Bool
    @State private var recording = false
    @State private var message: String?
    @State private var monitor: Any?

    var body: some View {
        LabeledContent(tx("Kısayol", "Shortcut")) {
            HStack(spacing: 8) {
                Text(recording ? tx("Bir kısayola basın…", "Press a shortcut…") : display)
                    .monospacedDigit()
                    .foregroundStyle(recording ? .secondary : .primary)
                Button(recording ? tx("Vazgeç", "Cancel") : tx("Değiştir", "Change")) { toggle() }
            }
        }
        .onDisappear { stop() }
        if let message {
            Text(message).font(.callout).foregroundStyle(.red)
        }
    }

    private func toggle() {
        if recording { stop(); return }
        message = nil
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            capture(event)
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func capture(_ event: NSEvent) {
        if Int(event.keyCode) == kVK_Escape { stop(); return }
        let flags = event.modifierFlags
        let control = flags.contains(.control), option = flags.contains(.option)
        let shift = flags.contains(.shift), command = flags.contains(.command)
        guard ShortcutFormat.isAcceptable(control: control, option: option, shift: shift, command: command) else {
            message = tx("Kısayolda ⌃, ⌥ ya da ⌘ tuşlarından biri olmalı.", "A shortcut needs ⌃, ⌥ or ⌘.")
            return
        }
        var carbon = 0
        if control { carbon |= controlKey }
        if option { carbon |= optionKey }
        if shift { carbon |= shiftKey }
        if command { carbon |= cmdKey }
        let key = Int(event.keyCode) == kVK_Space
            ? "Space"
            : (event.charactersIgnoringModifiers ?? "").uppercased(with: Locale(identifier: "tr_TR"))
        let next = Shortcut(
            keyCode: UInt32(event.keyCode),
            carbonModifiers: UInt32(carbon),
            display: ShortcutFormat.display(control: control, option: option, shift: shift, command: command, key: key)
        )
        stop()
        if !onSet(next) {
            message = tx("\(next.display) başka bir uygulamada kullanılıyor.", "\(next.display) is used by another app.")
        }
    }
}
