import AppKit
import BerthCore
import SwiftUI

/// Menü çubuğunda yan yana bölgeler için sabit ⇄ simgesi.
///
/// İmleç üzerinde 0,4 sn durunca iki bölge yer değiştirir (sıcak köşe gibi; yeniden tetiklemek için
/// imleç çıkıp tekrar gelmeli). Tıklanınca "Bölgeler" kartı açılır: iki tarafın pencereleri
/// (tıklanan öne gelir), katman geçişi ve hazır oranlar. Menü çubuğunun hangi ekranda olduğuna göre
/// o ekranı yönetir.
@MainActor
final class RegionMenu {
    struct Item: Identifiable, Equatable {
        let id: CGWindowID
        let pid: pid_t
        let app: String
        let title: String
    }

    struct Snapshot: Equatable {
        let display: CGDirectDisplayID
        let left: [Item]
        let right: [Item]
        /// Sol bölgenin toplam genişlikteki payı.
        let ratio: Double
    }

    var snapshot: ((CGDirectDisplayID) -> Snapshot?)?
    var onSwap: ((CGDirectDisplayID) -> Void)?
    var onCycle: ((CGDirectDisplayID, SplitHandles.Side) -> Void)?
    var onRaise: ((Item) -> Void)?
    var onRatio: ((CGDirectDisplayID, Double) -> Void)?

    static let ratios: [Double] = [0.3, 0.4, 0.5, 0.6, 0.7]

    private var item: NSStatusItem?
    private var timer: Timer?
    private var tracker: HoverTracker?
    private var panel: NSPanel?
    private var hoverTimer: Timer?
    private var showWork: DispatchWorkItem?
    private var outsideSince: Date?
    private var lastCounts: (Int, Int)?
    /// Üzerinde durunca yer değiştirme: bekleme ve bu girişte tetiklendi mi.
    static let dwell: TimeInterval = 0.4
    private var dwellWork: DispatchWorkItem?
    private var firedThisHover = false

    func configure(enabled: Bool) {
        if enabled { install() } else { uninstall() }
    }

    /// İşlemlerden sonra sayılar ve kart yenilensin.
    func refreshSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated {
                self?.refresh()
                if self?.panel?.isVisible == true { self?.showCard() }
            }
        }
    }

    private func install() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: Self.imageSize.width + 6)
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp])
        item.button?.toolTip = nil
        self.item = item
        if let button = item.button {
            let tracker = HoverTracker { [weak self] inside in
                MainActor.assumeIsolated { inside ? self?.hoverBegan() : self?.hoverEnded() }
            }
            tracker.install(on: button)
            self.tracker = tracker
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    private func uninstall() {
        timer?.invalidate()
        timer = nil
        hideCard()
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
        tracker = nil
        lastCounts = nil
    }

    private var display: CGDirectDisplayID {
        item?.button?.window?.screen?.displayID ?? NSScreen.main?.displayID ?? CGMainDisplayID()
    }

    private func refresh() {
        guard let button = item?.button else { return }
        let current = snapshot?(display)
        let counts = current.map { ($0.left.count, $0.right.count) } ?? (-1, -1)
        if lastCounts.map({ $0 == counts }) == true, button.image != nil { return }
        lastCounts = counts
        button.image = Self.image()
        button.appearsDisabled = current == nil
    }

    /// Tıklama kartı açar ya da kapatır.
    @objc private func clicked() {
        dwellWork?.cancel()
        firedThisHover = true
        if panel?.isVisible == true { hideCard() } else { showCard() }
    }

    // MARK: Simge

    static let imageSize = NSSize(width: 18, height: 18)

    /// ⇄; şablon görüntü, menü çubuğu rengine uyar.
    static func image() -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .bold)
        let image = NSImage(systemSymbolName: "arrow.left.arrow.right.square", accessibilityDescription: tx("Bölgelerin yerini değiştir", "Swap areas"))?
            .withSymbolConfiguration(config) ?? NSImage()
        image.isTemplate = true
        return image
    }

    // MARK: Kart

    /// İmleç simgede `dwell` kadar durursa yer değiştirir; aynı girişte bir kez.
    private func hoverBegan() {
        outsideSince = nil
        guard !firedThisHover, panel?.isVisible != true else { return }
        dwellWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.firedThisHover, let frame = self.buttonFrame(),
                      frame.contains(NSEvent.mouseLocation) else { return }
                self.firedThisHover = true
                let display = self.display
                guard self.snapshot?(display) != nil else { return }
                self.onSwap?(display)
                self.refreshSoon()
            }
        }
        dwellWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.dwell, execute: work)
    }

    private func hoverEnded() {
        dwellWork?.cancel()
        firedThisHover = false
    }

    private func showCard() {
        guard let button = item?.button, let window = button.window else { return }
        let display = self.display
        let current = snapshot?(display)
        let view = RegionCard(snapshot: current,
                              swap: { [weak self] in self?.onSwap?(display); self?.refreshSoon() },
                              cycle: { [weak self] side in self?.onCycle?(display, side); self?.refreshSoon() },
                              raise: { [weak self] item in self?.onRaise?(item); self?.refreshSoon() },
                              ratio: { [weak self] value in self?.onRatio?(display, value); self?.refreshSoon() })
        let panel = self.panel ?? Self.makePanel()
        self.panel = panel
        let host = FirstMouseHostingView(rootView: AnyView(view))
        panel.contentView = host
        let size = host.fittingSize
        let buttonFrame = window.convertToScreen(button.convert(button.bounds, to: nil))
        var x = buttonFrame.midX - size.width / 2
        if let visible = window.screen?.visibleFrame { x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8) }
        panel.setFrame(NSRect(x: x, y: buttonFrame.minY - 6 - size.height, width: size.width, height: size.height), display: true)
        if !panel.isVisible { panel.orderFrontRegardless() }
        outsideSince = nil
        hoverTimer?.invalidate()
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watchPointer() }
        }
    }

    private func watchPointer() {
        guard let panel else { return }
        var area = panel.frame
        if let frame = buttonFrame() { area = area.union(frame) }
        if area.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation) {
            outsideSince = nil
        } else if let since = outsideSince {
            if Date().timeIntervalSince(since) > 0.35 { hideCard() }
        } else {
            outsideSince = Date()
        }
    }

    private func hideCard() {
        showWork?.cancel()
        hoverTimer?.invalidate()
        hoverTimer = nil
        panel?.orderOut(nil)
    }

    private func buttonFrame() -> NSRect? {
        guard let button = item?.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        return panel
    }
}

// MARK: - Kart görünümü

private struct RegionCard: View {
    let snapshot: RegionMenu.Snapshot?
    let swap: () -> Void
    let cycle: (SplitHandles.Side) -> Void
    let raise: (RegionMenu.Item) -> Void
    let ratio: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.split.2x1.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)))
                Text(tx("Bölgeler", "Areas")).font(.system(size: 13, weight: .semibold))
                Spacer()
                if let snapshot {
                    Text("\(Int((snapshot.ratio * 100).rounded())) / \(100 - Int((snapshot.ratio * 100).rounded()))")
                        .font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if let snapshot {
                HStack(alignment: .top, spacing: 6) {
                    column(snapshot.left, side: .left)
                        .frame(width: 300 * snapshot.ratio)
                    Button(action: swap) {
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 28)
                    column(snapshot.right, side: .right)
                        .frame(width: 300 * (1 - snapshot.ratio))
                }
                HStack(spacing: 4) {
                    ForEach(RegionMenu.ratios, id: \.self) { value in
                        let current = abs(snapshot.ratio - value) < 0.03
                        Button { ratio(value) } label: {
                            Text("\(Int(value * 100))/\(Int((1 - value) * 100 + 0.5))")
                                .font(.system(size: 11, weight: current ? .bold : .medium)).monospacedDigit()
                                .frame(maxWidth: .infinity, minHeight: 24)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(current ? Color.orange.opacity(0.28) : Color.primary.opacity(0.07)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                Text(tx("Bu ekranda yan yana iki bölge yok. İki pencereyi sola ve sağa yaslayın.", "No two side-by-side areas on this screen. Snap two windows left and right."))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(width: 360)
        .background(VisualEffect().clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12)))
    }

    private func column(_ items: [RegionMenu.Item], side: SplitHandles.Side) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(side == .left ? tx("SOL", "LEFT") : tx("SAĞ", "RIGHT"))
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if items.count > 1 {
                    Button { cycle(side) } label: {
                        Image(systemName: "square.3.layers.3d.down.right").font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.orange)
                }
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                WindowRow(item: item, top: index == 0) { raise(item) }
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
    }
}

private struct WindowRow: View {
    let item: RegionMenu.Item
    let top: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon = NSRunningApplication(processIdentifier: item.pid)?.icon {
                    Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.app).font(.system(size: 11.5, weight: top ? .semibold : .regular)).lineLimit(1)
                    if !item.title.isEmpty {
                        Text(item.title).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(top ? Color.orange.opacity(0.18) : Color.primary.opacity(hover ? 0.1 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
