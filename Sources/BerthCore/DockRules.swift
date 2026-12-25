import Foundation

/// Berth Dock'unun kendi sabitleri: ilk kullanımda macOS Dock'undan alınır, sonra Berth'te yaşar
/// (macOS'un Dock'u yeniden başlatılmadan sıralanıp değiştirilebilsin).
public struct DockPins: Equatable, Sendable {
    public private(set) var ids: [String]

    public init(_ ids: [String]) {
        var seen = Set<String>()
        self.ids = ids.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public func contains(_ id: String) -> Bool { ids.contains(id) }

    public mutating func pin(_ id: String) {
        if !contains(id) { ids.append(id) }
    }

    public mutating func unpin(_ id: String) { ids.removeAll { $0 == id } }

    /// Sürüklenen simge `next` simgesinin önüne bırakıldı (nil: listenin sonu); `previous` soldaki
    /// komşusu. Sabitlerin arasına bırakılan uygulama sabitlenir; sabit olmayanların arasına
    /// bırakılan sabit, sabitlerin sonuna gider; sabit olmayan orada kalır (değişiklik yok).
    public mutating func drop(_ id: String, previous: String?, next: String?) {
        guard id != next, id != previous else { return }
        if let next, contains(next) {
            ids.removeAll { $0 == id }
            ids.insert(id, at: ids.firstIndex(of: next) ?? ids.endIndex)
        } else if contains(id) || previous.map(contains) == true || previous == nil {
            ids.removeAll { $0 == id }
            ids.append(id)
        }
    }

    /// Dock'ta görünecek sıra: sabitler (`showsAllPins` değilse yalnızca `present` olanlar), sonra
    /// sabit olmayan `present` uygulamalar `others` sırasıyla.
    public func arrange(present: Set<String>, others: [String], showsAllPins: Bool) -> (pinned: [String], rest: [String]) {
        let pinned = ids.filter { showsAllPins || present.contains($0) }
        var seen = Set(ids)
        let rest = (others + present.sorted()).filter { present.contains($0) && seen.insert($0).inserted }
        return (pinned, rest)
    }
}

/// Uygulamanın menüsünde "yeni pencere" açan öğeyi bulur. ⌘N her uygulamada pencere açmıyor
/// (VS Code'da dosya, GitHub Desktop'ta depo, Mail'de ileti); öğenin adına bakılır.
/// Dock simgesine tıklanınca öne gelecek pencere.
public enum DockTarget {
    public enum Place: Int, Sendable {
        /// Şu anki masaüstünde görünüyor.
        case visible
        /// Başka masaüstünde, tam ekranda ya da gizli.
        case elsewhere
        case minimized
    }

    /// Önce bu masaüstünde görünenlerin en öndeki (en son kullanılan), yoksa uygulamanın son odaktaki
    /// penceresi, yoksa sıradaki; küçültülmüş olan en son. `rank`: ön-arka sırası, 0 en önde.
    public static func choose(from windows: [(id: UInt32, place: Place, rank: Int)], lastFocused: UInt32?) -> UInt32? {
        windows.min { a, b in
            if a.place != b.place { return a.place.rawValue < b.place.rawValue }
            if a.place != .visible, (a.id == lastFocused) != (b.id == lastFocused) { return a.id == lastFocused }
            return a.rank < b.rank
        }?.id
    }
}

public enum NewWindowItem {
    public struct Item: Equatable, Sendable {
        public let title: String
        /// ⌘ ile birlikte basılan harf; yoksa boş.
        public let key: String
        /// `AXMenuItemCmdModifiers`: 0 yalnız ⌘, 1 ⇧, 2 ⌥, 4 ⌃ (8: ⌘ yok).
        public let modifiers: Int
        public init(title: String, key: String, modifiers: Int) {
            self.title = title
            self.key = key
            self.modifiers = modifiers
        }
    }

    /// Dock menüsüne kendi öğesini koyan uygulamalar; öğe menü çubuğunda kısayolundan bulunur (dilden bağımsız).
    /// Windows App: "Connection Center" (⇧⌘K), kayıtlı bilgisayarlar ve yeni bağlantı.
    private static let dockExtras: [String: (key: String, modifiers: Int)] = ["com.microsoft.rdc.macos": ("K", 1)]

    public static func hasDockExtra(bundleID: String) -> Bool { dockExtras[bundleID] != nil }

    public static func isDockExtra(_ item: Item, bundleID: String) -> Bool {
        guard let extra = dockExtras[bundleID] else { return false }
        return item.key.uppercased() == extra.key && item.modifiers == extra.modifiers
    }

    /// Belgesi pencere olan uygulamalar: ⌘N'nin adı "Yeni Belge" gibi olsa da yeni pencere açar.
    static let documentApps: Set<String> = [
        "com.microsoft.Excel", "com.microsoft.Word", "com.microsoft.Powerpoint", "com.apple.TextEdit",
        "com.apple.iWork.Pages", "com.apple.iWork.Numbers", "com.apple.iWork.Keynote",
    ]
    private static let windowWords = ["window", "pencere", "fenster", "fenêtre", "ventana", "finestra", "janela", "venster", "окно", "ウインドウ", "ウィンドウ", "窗口", "視窗", "윈도우"]

    public static func choose(from items: [Item], bundleID: String?) -> Int? {
        func isN(_ item: Item) -> Bool { item.key.uppercased() == "N" && item.modifiers < 8 }
        func namesWindow(_ item: Item) -> Bool {
            let title = item.title.lowercased()
            return windowWords.contains { title.contains($0) }
        }
        // En az niteleyicili olan önce: ⌘N, ⇧⌘N, ⌥⌘N. Gizli pencere (Chrome ⇧⌘N) ⌘N'den sonra gelir.
        let named = items.indices.filter { isN(items[$0]) && namesWindow(items[$0]) }
        if let best = named.min(by: { items[$0].modifiers < items[$1].modifiers }) { return best }
        guard let bundleID, documentApps.contains(bundleID) else { return nil }
        return items.firstIndex { isN($0) && $0.modifiers == 0 }
    }
}
