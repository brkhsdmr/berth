import AppKit
import BerthCore
import SwiftUI

/// Yan yana iki bölgenin arasındaki bölme çizgisinde duran küçük tutamaç.
///
/// Normalde ince bir çizgi; imleç gelince büyür: ◀ sol bölgede katman değiştir, ⇄ yer değiştir,
/// ▶ sağ bölgede katman değiştir. Sürüklenince çizgi kayar ve iki bölge yeniden boyutlanır, çift
/// tık eşitler. Her ekranın kendi tutamacı olur; ekranda yan yana iki pencere yoksa görünmez.
///
/// Pencere düzeni olaylarla (uygulama değişimi, alan değişimi, kendi işlemlerimiz) ve saniyede bir
/// `CGWindowList` ile denetlenir: izin istemez, ucuzdur.
@MainActor
final class SplitHandles {
    enum Position: String, CaseIterable {
        case top, middle, bottom

        var label: String {
            switch self {
            case .top: return tx("Üstte", "Top")
            case .middle: return tx("Ortada", "Middle")
            case .bottom: return tx("Altta", "Bottom")
            }
        }
    }

    enum Side { case left, right }

    /// Bir ekrandaki bölme durumu (koordinatlar CG: sol üst orijin).
    struct State: Equatable {
        let displayID: CGDirectDisplayID
        let dividerX: CGFloat
        let span: ClosedRange<CGFloat>
        let leftCount: Int
        let rightCount: Int
        let leftNames: String
        let rightNames: String
    }

    var states: (() -> [State])?
    var onSwap: ((CGDirectDisplayID) -> Void)?
    var onCycle: ((CGDirectDisplayID, Side) -> Void)?
    var onResize: ((CGDirectDisplayID, CGFloat) -> Void)?
    var onEven: ((CGDirectDisplayID) -> Void)?

    private var enabled = false
    private var position = Position.middle
    private var lineVisible = true
    private var handles: [CGDirectDisplayID: HandlePanel] = [:]
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var pending: DispatchWorkItem?

    func configure(enabled: Bool, position: Position, lineVisible: Bool) {
        self.enabled = enabled
        self.position = position
        self.lineVisible = lineVisible
        if enabled { start() } else { stop() }
        refresh()
    }

    /// Kendi işlemlerimizden sonra: pencereler yerleşince yeniden bakılır.
    func refreshSoon() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSoon() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSoon() }
        })
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    private func refresh() {
        let current = enabled ? (states?() ?? []) : []
        let byDisplay = Dictionary(current.map { ($0.displayID, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, handle) in handles where byDisplay[id] == nil {
            handle.close()
            handles[id] = nil
        }
        for (id, state) in byDisplay {
            let handle = handles[id] ?? makeHandle(display: id)
            handles[id] = handle
            handle.update(state: state, position: position, lineVisible: lineVisible)
        }
    }

    private func makeHandle(display: CGDirectDisplayID) -> HandlePanel {
        let handle = HandlePanel()
        handle.onSwap = { [weak self] in self?.onSwap?(display) }
        handle.onCycle = { [weak self] side in self?.onCycle?(display, side) }
        handle.onResize = { [weak self] x in self?.onResize?(display, x) }
        handle.onEven = { [weak self] in self?.onEven?(display) }
        return handle
    }
}

// MARK: - Panel

/// Bir ekranın tutamacı: odak almayan küçük panel ve sürüklerken gösterilen kılavuz çizgi.
@MainActor
private final class HandlePanel {
    var onSwap: (() -> Void)?
    var onCycle: ((SplitHandles.Side) -> Void)?
    var onResize: ((CGFloat) -> Void)?
    var onEven: (() -> Void)?

    private let model = HandleModel()
    private let panel: NSPanel
    private let guide: NSPanel
    private var state: SplitHandles.State?
    private var position = SplitHandles.Position.middle
    private var collapseWork: DispatchWorkItem?
    /// Sürükleme imlecin ekran konumuyla izlenir: panel de kaydığı için görünümün kendi ölçüsü kayar.
    private var dragStartX: CGFloat?

    static let collapsedSize = CGSize(width: 16, height: 76)
    static let expandedSize = CGSize(width: 190, height: 44)

    init() {
        panel = Self.makePanel()
        guide = Self.makePanel()
        guide.ignoresMouseEvents = true
        guide.contentView = NSHostingView(rootView: GuideLine())

        let view = HandleView(model: model,
                              swap: { [weak self] in self?.onSwap?() },
                              cycle: { [weak self] side in self?.onCycle?(side) },
                              dragChanged: { [weak self] dx in self?.dragChanged(dx) },
                              dragEnded: { [weak self] dx in self?.dragEnded(dx) },
                              even: { [weak self] in self?.onEven?() })
        let host = TrackingHostingView(rootView: view)
        host.onHover = { [weak self] inside in self?.hover(inside) }
        panel.contentView = host
    }

    func update(state: SplitHandles.State, position: SplitHandles.Position, lineVisible: Bool) {
        guard !model.dragging else { return }
        self.position = position
        model.lineVisible = lineVisible
        model.leftCount = state.leftCount
        model.rightCount = state.rightCount
        model.leftNames = state.leftNames
        model.rightNames = state.rightNames
        if state != self.state {
            self.state = state
            layout()
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func close() {
        panel.orderOut(nil)
        guide.orderOut(nil)
    }

    private func hover(_ inside: Bool) {
        collapseWork?.cancel()
        if inside {
            guard !model.expanded else { return }
            model.expanded = true
            layout()
        } else {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.model.dragging else { return }
                    self.model.expanded = false
                    self.layout()
                }
            }
            collapseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
        }
    }

    /// Panel çizginin üstüne, seçilen dikey konuma yerleşir (CG → AppKit koordinatı).
    private func layout(dragOffset: CGFloat = 0) {
        guard let state else { return }
        let size = model.expanded ? Self.expandedSize : Self.collapsedSize
        let span = state.span
        let margin: CGFloat = 70
        let cgCenterY: CGFloat
        switch position {
        case .top: cgCenterY = min(span.lowerBound + margin, (span.lowerBound + span.upperBound) / 2)
        case .middle: cgCenterY = (span.lowerBound + span.upperBound) / 2
        case .bottom: cgCenterY = max(span.upperBound - margin, (span.lowerBound + span.upperBound) / 2)
        }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        let x = state.dividerX + dragOffset - size.width / 2
        let y = mainHeight - cgCenterY - size.height / 2
        panel.setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height), display: true)
    }

    private func dragChanged(_: CGFloat) {
        guard let state else { return }
        let mouseX = NSEvent.mouseLocation.x
        if dragStartX == nil { dragStartX = mouseX }
        let dx = mouseX - (dragStartX ?? mouseX)
        model.dragging = true
        layout(dragOffset: dx)
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        let span = state.span
        guide.setFrame(NSRect(x: (state.dividerX + dx - 2).rounded(), y: mainHeight - span.upperBound,
                              width: 4, height: span.upperBound - span.lowerBound), display: true)
        if !guide.isVisible { guide.orderFrontRegardless() }
    }

    private func dragEnded(_: CGFloat) {
        let dx = dragStartX.map { NSEvent.mouseLocation.x - $0 } ?? 0
        dragStartX = nil
        guide.orderOut(nil)
        model.dragging = false
        guard let state else { return }
        if abs(dx) >= 4 { onResize?(state.dividerX + dx) }
        layout(dragOffset: dx)
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        return panel
    }
}

/// İmleç girişini bildiren, ilk tıkı kabul eden barındırıcı (odak almayan panelde).
private final class TrackingHostingView: NSHostingView<HandleView> {
    var onHover: ((Bool) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

@MainActor
private final class HandleModel: ObservableObject {
    @Published var expanded = false
    @Published var dragging = false
    @Published var lineVisible = true
    @Published var leftCount = 1
    @Published var rightCount = 1
    @Published var leftNames = ""
    @Published var rightNames = ""
}

// MARK: - Görünüm

private struct HandleView: View {
    @ObservedObject var model: HandleModel
    let swap: () -> Void
    let cycle: (SplitHandles.Side) -> Void
    let dragChanged: (CGFloat) -> Void
    let dragEnded: (CGFloat) -> Void
    let even: () -> Void

    var body: some View {
        ZStack {
            if model.expanded { expanded } else { collapsed }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.12), value: model.expanded)
    }

    /// İnce çizgi; görünmez seçilse de imleç yakalanabilsin diye neredeyse saydam bir alan kalır.
    private var collapsed: some View {
        ZStack {
            Rectangle().fill(Color.white.opacity(0.015))
            Capsule()
                .fill(LinearGradient(colors: [.orange, .pink], startPoint: .top, endPoint: .bottom))
                .frame(width: 5, height: 56)
                .opacity(model.lineVisible ? 0.85 : 0)
                .shadow(color: .black.opacity(0.25), radius: 2)
        }
    }

    private var expanded: some View {
        HStack(spacing: 4) {
            SideButton(symbol: "chevron.left", count: model.leftCount, names: model.leftNames, leading: true) { cycle(.left) }
            Button(action: swap) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 30)
                    .background(Capsule().fill(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)))
            }
            .buttonStyle(.plain)
            .help(tx("Bölgelerin yerini değiştir", "Swap the areas"))
            SideButton(symbol: "chevron.right", count: model.rightCount, names: model.rightNames, leading: false) { cycle(.right) }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            Capsule()
                .fill(.regularMaterial)
                .overlay(Capsule().strokeBorder(.white.opacity(0.18)))
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        )
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .onChanged { dragChanged($0.translation.width) }
                .onEnded { dragEnded($0.translation.width) }
        )
        .simultaneousGesture(TapGesture(count: 2).onEnded { even() })
        .help(tx("Sürükle: çizgiyi kaydır · Çift tık: eşitle", "Drag: move the divider · Double-click: make even"))
    }
}

private struct SideButton: View {
    let symbol: String
    let count: Int
    let names: String
    let leading: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if leading { Image(systemName: symbol).font(.system(size: 11, weight: .bold)) }
                Text("\(count)").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                if !leading { Image(systemName: symbol).font(.system(size: 11, weight: .bold)) }
            }
            .foregroundStyle(count > 1 ? Color.primary : Color.secondary.opacity(0.6))
            .frame(width: 52, height: 30)
            .background(Capsule().fill(Color.primary.opacity(hover && count > 1 ? 0.14 : 0.06)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(count < 2)
        .onHover { hover = $0 }
        .help(count > 1
              ? tx("Bu taraftaki \(count) pencere arasında geç: \(names)", "Cycle the \(count) windows on this side: \(names)")
              : tx("Bu tarafta tek pencere var: \(names)", "Only one window on this side: \(names)"))
    }
}

private struct GuideLine: View {
    var body: some View {
        Capsule()
            .fill(LinearGradient(colors: [.orange, .pink], startPoint: .top, endPoint: .bottom))
            .opacity(0.8)
    }
}
