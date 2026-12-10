import AppKit
import BerthCore
import SwiftUI

/// Ekranın istenen yerine sabitlenen yuvarlak simge.
///
/// - Simgeye tıklamak iki bölgenin yerini değiştirir (en sık iş, menüye girmeden).
/// - Üzerine gelince düğmeler simgenin çevresine, ekranın içine doğru yarım daire halinde açılır:
///   Sol katman, Yer değiştir, Eşitle, Sağ katman. Hepsi simgeden aynı uzaklıkta; seçim yönle olur.
/// - Bir düğmenin üzerine gelince etkilenecek bölge ekranda turuncu bir katmanla gösterilir.
/// - Düğmeler tıklamayla çalışır; ayarda seçilirse üzerinde 0,4 sn durmak da yeter.
///
/// Dock kipinde simge yoktur: Berth'in Dock simgesinin üzerine gelince aynı yay simgenin üstünde
/// açılır, Dock simgesine tıklamak yer değiştirir (`AppController.applicationShouldHandleReopen`).
///
/// Simge sürüklenerek taşınır; bırakılınca ekran kenarına yakınsa oraya yapışır, yeri ekranla
/// birlikte saklanır (ekran oranı olarak). Tam ekran alanlarda görünmez; sahne açıkken ve uzak
/// masaüstü öndeyken gizlenir.
@MainActor
final class RegionPalette {
    /// Paletin bulunduğu ekrandaki bölgeler (CG koordinatı: sol üst orijin).
    struct Info: Equatable {
        let left: Int
        let right: Int
        let leftFrame: CGRect
        let rightFrame: CGRect
        let evenX: CGFloat
    }

    enum Target: CaseIterable { case left, swap, even, right }
    enum Mode { case floating, dock }

    let mode: Mode

    init(mode: Mode = .floating) {
        self.mode = mode
        model.showsKnob = mode == .floating
    }

    var info: ((CGDirectDisplayID) -> Info?)?
    var isHidden: (() -> Bool)?
    var onSwap: ((CGDirectDisplayID) -> Void)?
    var onCycle: ((CGDirectDisplayID, SplitHandles.Side) -> Void)?
    var onEven: ((CGDirectDisplayID) -> Void)?

    static let dwell: TimeInterval = 0.4
    static let knob: CGFloat = 42
    static let radius: CGFloat = 84
    static let button: CGFloat = 48
    /// Açıkken panelin kenarı: yay ve etiketler sığsın.
    static let expandedSide: CGFloat = (radius + button) * 2 + 24
    private static let positionKey = "regionPalettePosition"
    private static let snapDistance: CGFloat = 24
    private static let edgeGap: CGFloat = 6

    private let model = PaletteModel()
    private var panel: NSPanel?
    private var overlay: NSPanel?
    private var timer: Timer?
    private var pointerTimer: Timer?
    /// Simgenin ekran koordinatlarındaki (AppKit) merkezi; panel buna göre yerleşir.
    private var anchor = NSPoint.zero
    private var outsideSince: Date?

    func configure(enabled: Bool, hover: Bool) {
        model.hoverMode = hover
        if enabled { install() } else { uninstall() }
    }

    func refreshSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func install() {
        guard panel == nil else { refresh(); return }
        let panel = Self.makePanel()
        // Dock'un üstünde görünmesi gerekir: Dock katmanı yüzen pencerelerin üstünde.
        if mode == .dock { panel.level = .popUpMenu }
        let host = PaletteHostingView(rootView: AnyView(PaletteView(
            model: model,
            enter: { [weak self] in self?.expand() },
            perform: { [weak self] target in self?.perform(target) },
            preview: { [weak self] target in self?.preview(target) })))
        if mode == .floating {
            host.knobClicked = { [weak self] in self?.perform(.swap) }
            host.dragged = { [weak self] in self?.dragged() }
        }
        panel.contentView = host
        self.panel = panel

        let overlay = Self.makePanel()
        overlay.ignoresMouseEvents = true
        if mode == .dock { overlay.level = .popUpMenu }
        overlay.contentView = NSHostingView(rootView: PreviewOverlay(model: model))
        self.overlay = overlay

        if mode == .floating { restorePosition() }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    private func uninstall() {
        timer?.invalidate()
        timer = nil
        pointerTimer?.invalidate()
        pointerTimer = nil
        panel?.orderOut(nil)
        overlay?.orderOut(nil)
        panel = nil
        overlay = nil
    }

    private var screen: NSScreen? {
        let point = mode == .dock && !model.expanded ? NSEvent.mouseLocation : anchor
        return NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
    }

    private var display: CGDirectDisplayID {
        screen?.displayID ?? CGMainDisplayID()
    }

    /// Dock simgesine tıklandı (Dock kipi).
    func performDockClick() {
        perform(.swap)
    }

    /// Berth'in Dock simgesinin üzerine gelindi (Dock kipi). Kare CG koordinatında.
    func dockHovered(_ frame: CGRect) {
        guard mode == .dock, panel != nil, isHidden?() != true else { return }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        let center = NSPoint(x: frame.midX, y: mainHeight - frame.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
        let target = screen?.frame ?? .zero
        let angle = atan2(Double(target.midY - center.y), Double(target.midX - center.x))
        // Yayın merkezi simgenin ekran içine bakan kenarı: düğmeler simgenin üstüne binmez.
        let half = min(frame.width, frame.height) / 2
        anchor = NSPoint(x: center.x + CGFloat(cos(angle)) * half, y: center.y + CGFloat(sin(angle)) * half)
        model.info = info?(screen?.displayID ?? CGMainDisplayID())
        model.direction = angle
        outsideSince = nil
        if !model.expanded {
            model.expanded = true
            place()
            panel?.orderFrontRegardless()
            startWatching()
        }
    }

    private func perform(_ target: Target) {
        let display = self.display
        guard info?(display) != nil else { return }
        switch target {
        case .left: onCycle?(display, .left)
        case .right: onCycle?(display, .right)
        case .swap: onSwap?(display)
        case .even: onEven?(display)
        }
        refreshSoon()
    }

    private func refresh() {
        guard let panel else { return }
        if isHidden?() == true {
            if panel.isVisible { collapse(); panel.orderOut(nil) }
            return
        }
        let current = info?(display)
        if model.info != current { model.info = current }
        if mode == .floating, !panel.isVisible { panel.orderFrontRegardless() }
    }

    // MARK: Açılma

    private func expand() {
        outsideSince = nil
        guard !model.expanded, NSEvent.pressedMouseButtons == 0 else { return }
        model.direction = inwardAngle()
        model.expanded = true
        place()
        startWatching()
    }

    private func startWatching() {
        pointerTimer?.invalidate()
        pointerTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watchPointer() }
        }
    }

    /// İmleç simgeden yay + düğme uzaklığından çıkıp 0,4 sn dönmezse kapanır.
    private func watchPointer() {
        guard NSEvent.pressedMouseButtons == 0 else { return }
        let mouse = NSEvent.mouseLocation
        let distance = hypot(mouse.x - anchor.x, mouse.y - anchor.y)
        if distance <= Self.radius + Self.button * 0.75 {
            outsideSince = nil
        } else if let since = outsideSince {
            if Date().timeIntervalSince(since) > 0.4 { collapse() }
        } else {
            outsideSince = Date()
        }
    }

    private func collapse() {
        pointerTimer?.invalidate()
        pointerTimer = nil
        preview(nil)
        guard model.expanded else { return }
        model.expanded = false
        if mode == .dock { panel?.orderOut(nil) } else { place() }
    }

    /// Simgeden ekranın ortasına bakan açı (AppKit: y yukarı, radyan).
    private func inwardAngle() -> Double {
        guard let frame = screen?.visibleFrame else { return .pi }
        return atan2(Double(frame.midY - anchor.y), Double(frame.midX - anchor.x))
    }

    /// Panel hep simge merkezine oturur; açıkken ekrandan taşan saydam kısım sorun değil.
    private func place() {
        guard let panel else { return }
        let side = model.expanded ? Self.expandedSide : Self.knob
        panel.setFrame(NSRect(x: (anchor.x - side / 2).rounded(), y: (anchor.y - side / 2).rounded(), width: side, height: side), display: true)
    }

    // MARK: Önizleme

    private func preview(_ target: Target?) {
        guard let overlay, let panel else { return }
        model.previewing = target
        guard target != nil, model.info != nil, let screen else {
            overlay.orderOut(nil)
            return
        }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        model.overlayOrigin = CGPoint(x: screen.frame.minX, y: mainHeight - screen.frame.maxY)
        overlay.setFrame(screen.frame, display: true)
        if !overlay.isVisible { overlay.orderFrontRegardless() }
        panel.orderFrontRegardless()
    }

    // MARK: Konum

    /// Simge sürüklenip bırakıldı: kenara yapışır ve kaydedilir.
    private func dragged() {
        guard let panel else { return }
        let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let half = Self.knob / 2
        var x = center.x, y = center.y
        if x - half - visible.minX < Self.snapDistance { x = visible.minX + Self.edgeGap + half }
        if visible.maxX - x - half < Self.snapDistance { x = visible.maxX - Self.edgeGap - half }
        if y - half - visible.minY < Self.snapDistance { y = visible.minY + Self.edgeGap + half }
        if visible.maxY - y - half < Self.snapDistance { y = visible.maxY - Self.edgeGap - half }
        x = min(max(x, visible.minX + half), visible.maxX - half)
        y = min(max(y, visible.minY + half), visible.maxY - half)
        anchor = NSPoint(x: x, y: y)
        collapse()
        place()
        let fx = (x - half - visible.minX) / max(visible.width - Self.knob, 1)
        let fy = (y - half - visible.minY) / max(visible.height - Self.knob, 1)
        UserDefaults.standard.set(["display": Int(screen.displayID), "x": Double(fx), "y": Double(fy)], forKey: Self.positionKey)
        refresh()
    }

    /// Kayıtlı ekran ve oran; ilk açılışta ana ekranın sağ kenarının ortası.
    private func restorePosition() {
        let saved = UserDefaults.standard.dictionary(forKey: Self.positionKey)
        let screen = NSScreen.screens.first { Int($0.displayID) == saved?["display"] as? Int } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        let half = Self.knob / 2
        let fx = CGFloat(saved?["x"] as? Double ?? 1)
        let fy = CGFloat(saved?["y"] as? Double ?? 0.5)
        anchor = NSPoint(x: visible.minX + half + fx * max(visible.width - Self.knob, 0) - (saved == nil ? Self.edgeGap : 0),
                         y: visible.minY + half + fy * max(visible.height - Self.knob, 0))
        place()
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: knob, height: knob), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        return panel
    }
}

/// Simgeye basılınca: sürüklenirse panel taşınır, kıpırdamadan bırakılırsa tıklama sayılır.
/// Simge dışındaki tıklar SwiftUI düğmelerine gider. Odak almayan panelde ilk tık da geçerli.
private final class PaletteHostingView: NSHostingView<AnyView> {
    var knobClicked: (() -> Void)?
    var dragged: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard knobClicked != nil, hypot(point.x - bounds.midX, point.y - bounds.midY) <= RegionPalette.knob / 2, let window else {
            super.mouseDown(with: event)
            return
        }
        let start = window.frame.origin
        window.performDrag(with: event)
        let end = window.frame.origin
        if hypot(end.x - start.x, end.y - start.y) < 3 {
            if end != start { window.setFrameOrigin(start) }
            knobClicked?()
        } else {
            dragged?()
        }
    }
}

@MainActor
private final class PaletteModel: ObservableObject {
    @Published var info: RegionPalette.Info?
    @Published var hoverMode = false
    @Published var expanded = false
    @Published var direction: Double = .pi
    @Published var previewing: RegionPalette.Target?
    @Published var overlayOrigin: CGPoint = .zero
    @Published var showsKnob = true
}

// MARK: - Görünüm

private let gradient = LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)

private struct PaletteView: View {
    @ObservedObject var model: PaletteModel
    let enter: () -> Void
    let perform: (RegionPalette.Target) -> Void
    let preview: (RegionPalette.Target?) -> Void
    @State private var shown = false

    /// Yay üzerindeki dört konum (simgeye göre, SwiftUI: y aşağı). Sol katman yayın solundaki /
    /// üstündeki ucuna, sağ katman öbür ucuna düşer.
    private var slots: [(RegionPalette.Target, CGSize)] {
        let offsets: [Double] = [-1.5, -0.5, 0.5, 1.5].map { $0 * .pi / 4.4 }
        var points = offsets.map { offset -> CGSize in
            let angle = model.direction + offset
            return CGSize(width: cos(angle) * RegionPalette.radius, height: -sin(angle) * RegionPalette.radius)
        }
        let first = points[0], last = points[3]
        if first.width > last.width + 1 || (abs(first.width - last.width) <= 1 && first.height > last.height) {
            points.reverse()
        }
        return Array(zip(RegionPalette.Target.allCases, points))
    }

    var body: some View {
        ZStack {
            if model.expanded {
                ForEach(slots, id: \.0) { target, offset in
                    RadialButton(target: target, info: model.info, hoverMode: model.hoverMode,
                                 perform: { perform(target) }, preview: preview)
                        .offset(shown ? offset : .zero)
                        .scaleEffect(shown ? 1 : 0.3)
                        .opacity(shown ? 1 : 0)
                }
            }
            if model.showsKnob {
                knob
                    .onHover { if $0 { enter() } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: model.expanded) { _, expanded in
            if expanded {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.78)) { shown = true }
            } else {
                shown = false
            }
        }
    }

    private var knob: some View {
        ZStack {
            Circle().fill(gradient)
            Circle().strokeBorder(.white.opacity(0.4), lineWidth: 1)
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: RegionPalette.knob - 6, height: RegionPalette.knob - 6)
        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
        .opacity(model.expanded || model.info != nil ? 1 : 0.45)
        .frame(width: RegionPalette.knob, height: RegionPalette.knob)
        .help(tx("Tıkla: yer değiştir · Sürükle: taşı", "Click: swap · Drag: move"))
    }
}

private struct RadialButton: View {
    let target: RegionPalette.Target
    let info: RegionPalette.Info?
    let hoverMode: Bool
    let perform: () -> Void
    let preview: (RegionPalette.Target?) -> Void
    @State private var hover = false
    @State private var dwell: DispatchWorkItem?
    @State private var progress: CGFloat = 0

    private var symbol: String {
        switch target {
        case .left: return "rectangle.lefthalf.inset.filled"
        case .swap: return "arrow.left.arrow.right"
        case .even: return "equal"
        case .right: return "rectangle.righthalf.inset.filled"
        }
    }

    private var label: String {
        switch target {
        case .left: return tx("Sol katman", "Left layer")
        case .swap: return tx("Yer değiştir", "Swap")
        case .even: return tx("Eşitle", "Even")
        case .right: return tx("Sağ katman", "Right layer")
        }
    }

    private var badge: Int? {
        switch target {
        case .left: return info?.left
        case .right: return info?.right
        default: return nil
        }
    }

    private var enabled: Bool {
        guard info != nil else { return false }
        if let badge { return badge > 1 }
        return true
    }

    var body: some View {
        VStack(spacing: 3) {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    Circle().fill(.regularMaterial)
                    Circle().fill(gradient).opacity(hover && enabled ? 1 : 0)
                    Circle().strokeBorder(.white.opacity(0.22))
                    if hoverMode, progress > 0 {
                        Circle().trim(from: 0, to: progress)
                            .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .padding(2)
                    }
                    Image(systemName: symbol)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(hover && enabled ? Color.white : (enabled ? Color.primary : Color.secondary.opacity(0.5)))
                }
                .frame(width: RegionPalette.button, height: RegionPalette.button)
                .shadow(color: .black.opacity(0.28), radius: 5, y: 1)
                if let badge, badge > 1 {
                    Text("\(badge)")
                        .font(.system(size: 10, weight: .bold)).monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(minWidth: 17, minHeight: 17)
                        .background(Circle().fill(Color.orange))
                        .overlay(Circle().strokeBorder(.white.opacity(0.6)))
                }
            }
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(.regularMaterial))
                .opacity(enabled ? 1 : 0.6)
        }
        .contentShape(Rectangle())
        .onTapGesture { if enabled { cancelDwell(); perform() } }
        .onHover { inside in
            hover = inside
            preview(inside && enabled ? target : nil)
            cancelDwell()
            guard inside, hoverMode, enabled else { return }
            withAnimation(.linear(duration: RegionPalette.dwell)) { progress = 1 }
            let work = DispatchWorkItem { perform(); progress = 0 }
            dwell = work
            DispatchQueue.main.asyncAfter(deadline: .now() + RegionPalette.dwell, execute: work)
        }
    }

    private func cancelDwell() {
        dwell?.cancel()
        dwell = nil
        progress = 0
    }
}

/// Üzerine gelinen düğmenin etkileyeceği bölge: ekranda yarı saydam turuncu katman.
private struct PreviewOverlay: View {
    @ObservedObject var model: PaletteModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let target = model.previewing, let info = model.info {
                switch target {
                case .left: area(info.leftFrame)
                case .right: area(info.rightFrame)
                case .swap:
                    area(info.leftFrame)
                    area(info.rightFrame)
                    arrows(info)
                case .even:
                    area(info.leftFrame, strong: false)
                    area(info.rightFrame, strong: false)
                    line(x: info.evenX, info: info)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeOut(duration: 0.12), value: model.previewing)
    }

    private func local(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: -model.overlayOrigin.x, dy: -model.overlayOrigin.y)
    }

    private func area(_ rect: CGRect, strong: Bool = true) -> some View {
        let frame = local(rect).insetBy(dx: 4, dy: 4)
        return RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.orange.opacity(strong ? 0.16 : 0.08))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.orange.opacity(0.85), lineWidth: 3))
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
    }

    private func arrows(_ info: RegionPalette.Info) -> some View {
        let left = local(info.leftFrame), right = local(info.rightFrame)
        let center = CGPoint(x: (left.maxX + right.minX) / 2, y: (min(left.minY, right.minY) + max(left.maxY, right.maxY)) / 2)
        return Image(systemName: "arrow.left.arrow.right.circle.fill")
            .font(.system(size: 64, weight: .bold))
            .foregroundStyle(.white, Color.orange)
            .shadow(color: .black.opacity(0.3), radius: 8)
            .frame(width: 80, height: 80)
            .offset(x: center.x - 40, y: center.y - 40)
    }

    private func line(x: CGFloat, info: RegionPalette.Info) -> some View {
        let left = local(info.leftFrame), right = local(info.rightFrame)
        let top = min(left.minY, right.minY), bottom = max(left.maxY, right.maxY)
        let localX = x - model.overlayOrigin.x
        return Capsule()
            .fill(Color.orange)
            .frame(width: 6, height: bottom - top)
            .shadow(color: .black.opacity(0.3), radius: 4)
            .offset(x: localX - 3, y: top)
    }
}
