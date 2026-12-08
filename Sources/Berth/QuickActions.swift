import AppKit
import BerthCore
import SwiftUI

/// Menü çubuğundaki Berth simgesinin üzerine gelince altında açılan hızlı işlemler paneli.
/// Sağ tık menüsünün yerini alır: sahne, ayarlar, çalışma düzenleri, uyku ve izinler tek bakışta.
///
/// Panel odak almaz (etkin uygulama değişmez); imleç simgeden ve panelden çıkınca kısa bir
/// gecikmeyle kapanır. Simge sol tıkla yine sahneyi açar.
@MainActor
final class QuickActionsPanel {
    struct Layout: Identifiable {
        var id: String { name }
        let name: String
        let detail: String
    }

    /// Panel her açılışta güncel durumla yeniden kurulur.
    struct Content {
        var layouts: [Layout]
        var clamshellEnabled: Bool
        var clamshellHolding: Bool
        var clamshellWithoutDisplay: Bool
        var missingScreenRecording: Bool
        var missingAccessibility: Bool
    }

    enum Action {
        case openScene, swapWindows, settings, saveLayout, restoreLayout(String), deleteLayout(String)
        case sleepNow, toggleClamshell, toggleClamshellWithoutDisplay
        case screenRecording, accessibility, quit
    }

    var content: (() -> Content)?
    var perform: ((Action) -> Void)?

    private weak var button: NSStatusBarButton?
    private var panel: NSPanel?
    private var hoverTimer: Timer?
    private var showWork: DispatchWorkItem?
    private var outsideSince: Date?
    private var tracking: HoverTracker?

    func attach(to button: NSStatusBarButton) {
        self.button = button
        let tracker = HoverTracker { [weak self] inside in
            MainActor.assumeIsolated { inside ? self?.hoverBegan() : nil }
        }
        tracker.install(on: button)
        tracking = tracker
    }

    var isVisible: Bool { panel?.isVisible == true }

    /// Simgenin üzerinde kısa bir bekleme: menü çubuğunda gezinirken her geçişte açılmasın.
    private func hoverBegan() {
        guard !isVisible else { outsideSince = nil; return }
        showWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.pointerOverButton() else { return }
                self.show()
            }
        }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    func show() {
        guard let button, let window = button.window, let content = content?() else { return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let root = QuickActionsView(content: content) { [weak self] action in
            switch action {
            case .toggleClamshell, .toggleClamshellWithoutDisplay:
                // Anahtarlar paneli kapatmaz, durum yerinde güncellenir.
                self?.perform?(action)
                self?.refresh()
            default:
                self?.hide()
                self?.perform?(action)
            }
        }
        let host = FirstMouseHostingView(rootView: AnyView(root))
        panel.contentView = host
        let size = host.fittingSize
        let buttonFrame = window.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = window.screen ?? NSScreen.main
        var x = buttonFrame.midX - size.width / 2
        if let visible = screen?.visibleFrame {
            x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        }
        let y = buttonFrame.minY - 6 - size.height
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 1
            }
        }
        outsideSince = nil
        startHoverWatch()
    }

    /// Bir anahtar değişince (ör. uyku ayarı) panel yerinde yenilenir.
    private func refresh() {
        guard isVisible else { return }
        show()
    }

    func hide() {
        showWork?.cancel()
        hoverTimer?.invalidate()
        hoverTimer = nil
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.1
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        }
    }

    /// İmleç simgeden ve panelden 0,35 sn çıkınca kapanır; aradaki boşlukta kapanmasın diye
    /// panel alanı simgeye kadar uzatılarak bakılır.
    private func startHoverWatch() {
        hoverTimer?.invalidate()
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel else { return }
                let mouse = NSEvent.mouseLocation
                var area = panel.frame
                if let buttonFrame = self.buttonFrame() { area = area.union(buttonFrame) }
                if area.insetBy(dx: -4, dy: -4).contains(mouse) {
                    self.outsideSince = nil
                } else if let since = self.outsideSince {
                    if Date().timeIntervalSince(since) > 0.35 { self.hide() }
                } else {
                    self.outsideSince = Date()
                }
            }
        }
    }

    private func buttonFrame() -> NSRect? {
        guard let button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private func pointerOverButton() -> Bool {
        buttonFrame()?.contains(NSEvent.mouseLocation) == true
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        return panel
    }
}

/// Durum çubuğu düğmesinde imleç girişini bildirir (çıkışı panel kendisi izler).
private final class HoverTracker: NSResponder {
    private let onChange: (Bool) -> Void
    init(onChange: @escaping (Bool) -> Void) {
        self.onChange = onChange
        super.init()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) desteklenmiyor") }

    func install(on view: NSView) {
        view.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { onChange(true) }
    override func mouseExited(with event: NSEvent) { onChange(false) }
}

/// Odak almayan panelde ilk tık da düğmeye gitsin.
private final class FirstMouseHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Görünüm

private struct QuickActionsView: View {
    let content: QuickActionsPanel.Content
    let perform: (QuickActionsPanel.Action) -> Void
    @State private var pendingDelete: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            swapButton
            tiles
            sleepSection
            if !content.layouts.isEmpty { layoutSection }
            if content.missingScreenRecording || content.missingAccessibility { permissionSection }
            Divider().opacity(0.5)
            HStack {
                Text("Berth \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button { perform(.quit) } label: {
                    Label(tx("Çık", "Quit"), systemImage: "power")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(width: 360)
        .background(VisualEffect().clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12)))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(LinearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)))
            Text(tx("Hızlı işlemler", "Quick Actions"))
                .font(.system(size: 13, weight: .semibold))
            Spacer()
        }
    }

    /// En sık iş: yan yana pencerelerin yerini değiştirmek, tam genişlikte.
    private var swapButton: some View {
        SwapButton { perform(.swapWindows) }
    }

    private var tiles: some View {
        HStack(spacing: 8) {
            Tile(symbol: "rectangle.3.group.fill", title: tx("Sahneyi aç", "Open Scene"), color: .blue) { perform(.openScene) }
            Tile(symbol: "square.and.arrow.down.fill", title: tx("Düzen kaydet", "Save Layout"), color: .green) { perform(.saveLayout) }
            Tile(symbol: "gearshape.fill", title: tx("Ayarlar", "Settings"), color: .gray) { perform(.settings) }
            Tile(symbol: "moon.zzz.fill", title: tx("Şimdi uyut", "Sleep Now"), color: .indigo) { perform(.sleepNow) }
        }
    }

    private var sleepSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(text: tx("Uyku", "Sleep"))
            VStack(spacing: 6) {
                Switch(symbol: "laptopcomputer", title: tx("Kapak kapalıyken uyuma", "Stay awake with the lid closed"),
                       detail: !content.clamshellEnabled ? tx("Kapalı", "Off")
                           : content.clamshellHolding ? tx("Etkin: Mac uyumuyor", "Active: the Mac stays awake")
                           : tx("Hazır: monitör bağlanınca etkinleşir", "Ready: turns on with a display"),
                       isOn: content.clamshellEnabled) {
                    perform(.toggleClamshell)
                }
                Switch(symbol: "display.trianglebadge.exclamationmark", title: tx("Monitör bağlı değilken de", "Without a display too"),
                       detail: tx("Kapak kapalıyken de, boşta da uyumaz", "No sleep with the lid closed or when idle"),
                       isOn: content.clamshellEnabled && content.clamshellWithoutDisplay) {
                    perform(.toggleClamshellWithoutDisplay)
                }
                .disabled(!content.clamshellEnabled)
                .opacity(content.clamshellEnabled ? 1 : 0.45)
            }
        }
    }

    private var layoutSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(text: tx("Çalışma düzenleri", "Workspace Layouts"))
            ForEach(content.layouts) { layout in
                Row(symbol: "rectangle.on.rectangle", title: layout.name, detail: layout.detail, tint: .teal) {
                    perform(.restoreLayout(layout.name))
                } trailing: {
                    Button {
                        if pendingDelete == layout.name { perform(.deleteLayout(layout.name)) } else { pendingDelete = layout.name }
                    } label: {
                        if pendingDelete == layout.name {
                            Text(tx("Sil?", "Delete?")).font(.caption.weight(.semibold)).foregroundStyle(.red)
                        } else {
                            Image(systemName: "trash").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(tx("Silmek için iki kez tıklayın", "Click twice to delete"))
                }
            }
        }
    }

    private var permissionSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(text: tx("İzinler", "Permissions"))
            if content.missingScreenRecording {
                Row(symbol: "exclamationmark.triangle.fill", title: tx("Ekran Kaydı iznini ver", "Grant Screen Recording"), detail: nil, tint: .orange) {
                    perform(.screenRecording)
                } trailing: { EmptyView() }
            }
            if content.missingAccessibility {
                Row(symbol: "exclamationmark.triangle.fill", title: tx("Erişilebilirlik iznini ver", "Grant Accessibility"), detail: nil, tint: .orange) {
                    perform(.accessibility)
                } trailing: { EmptyView() }
            }
        }
    }
}

private struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 2)
    }
}

private struct SwapButton: View {
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)))
                    .shadow(color: .orange.opacity(0.35), radius: hover ? 4 : 2, y: 1)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tx("Pencerelerin yerini değiştir", "Swap windows"))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(tx("Soldaki ile sağdaki yer değiştirir", "Left and right trade places"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(LinearGradient(colors: [Color.orange.opacity(hover ? 0.24 : 0.13), Color.pink.opacity(hover ? 0.2 : 0.09)], startPoint: .leading, endPoint: .trailing)))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.orange.opacity(hover ? 0.4 : 0.18)))
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.12), value: hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Simgeli büyük düğme.
private struct Tile: View {
    let symbol: String
    let title: String
    let color: Color
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(LinearGradient(colors: [color.opacity(0.95), color.opacity(0.7)], startPoint: .top, endPoint: .bottom)))
                    .shadow(color: color.opacity(0.35), radius: hover ? 4 : 2, y: 1)
                    .scaleEffect(hover ? 1.06 : 1)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 66)
            .padding(.horizontal, 4)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(color.opacity(hover ? 0.22 : 0.1)))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(color.opacity(hover ? 0.35 : 0.15)))
            .animation(.easeOut(duration: 0.12), value: hover)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Liste satırı: tıklayınca işlem, sağda isteğe bağlı ek düğme.
private struct Row<Trailing: View>: View {
    let symbol: String
    let title: String
    let detail: String?
    var tint: Color = .secondary
    let action: () -> Void
    @ViewBuilder let trailing: () -> Trailing
    @State private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: action) {
                HStack(spacing: 8) {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tint.opacity(0.18)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                        if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            trailing()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(hover ? 0.1 : 0)))
        .onHover { hover = $0 }
    }
}

/// Küçük anahtar: panel odak almadığı için SwiftUI Toggle yerine düğme.
private struct Switch: View {
    let symbol: String
    let title: String
    let detail: String?
    let isOn: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isOn ? Color.white : Color.indigo)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isOn ? Color.indigo : Color.indigo.opacity(0.15)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 6)
                Capsule()
                    .fill(isOn ? Color.indigo : Color.primary.opacity(0.2))
                    .frame(width: 30, height: 17)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 13, height: 13).padding(2).shadow(radius: 0.5)
                    }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(hover ? 0.11 : 0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
