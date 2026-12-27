import AppKit
import SwiftUI

/// Kopyalanan görüntü seçildiği yerden köşeye süzülür. Tıklayınca çizim açılır,
/// sürükleyince dosya olarak bırakılır.
@MainActor
final class Toast {
    static let shared = Toast()
    private var panel: NSPanel?
    private var timer: Timer?

    func show(image: CGImage, from start: CGRect, item: HistoryItem?) {
        hide(animated: false)
        let screen = NSScreen.screens.first { $0.frame.intersects(start) } ?? NSScreen.underMouse
        let aspect = CGFloat(image.width) / CGFloat(image.height)
        var size = CGSize(width: 200, height: 200 / aspect)
        if size.height > 140 { size = CGSize(width: max(56, 140 * aspect), height: 140) }
        size.height = max(size.height, 40)
        let area = screen.visibleFrame
        let end = CGRect(x: area.maxX - size.width - 20, y: area.minY + 20, width: size.width, height: size.height)

        let p = makePanel(start)
        let view = ShotToastView(image: image, item: item)
        view.onHover = { [weak self] inside in inside ? self?.timer?.invalidate() : self?.schedule(1.2) }
        view.onDone = { [weak self] in self?.hide(animated: false) }
        p.contentView = view
        HistoryStore.testRoot == nil ? p.orderFrontRegardless() : p.orderQuietly()
        panel = p
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { c in
            c.duration = still ? 0 : 0.36
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.9, 0.24, 1)
            p.animator().setFrame(end, display: true)
        } completionHandler: { MainActor.assumeIsolated { view.land() } }
        schedule(2.8)
    }

    func show(text: String, success: Bool) {
        hide(animated: false)
        let host = NSHostingView(rootView: TextToast(text: text, success: success))
        let size = host.fittingSize
        let area = NSScreen.underMouse.visibleFrame
        let end = CGRect(x: area.maxX - size.width - 20, y: area.minY + 20, width: size.width, height: size.height)
        let p = makePanel(end.offsetBy(dx: 0, dy: -size.height - 30))
        p.contentView = host
        HistoryStore.testRoot == nil ? p.orderFrontRegardless() : p.orderQuietly()
        panel = p
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.28
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.9, 0.24, 1)
            p.animator().setFrame(end, display: true)
        }
        schedule(success ? 2.4 : 1.6)
    }

    private func makePanel(_ frame: CGRect) -> NSPanel {
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        return p
    }

    private func schedule(_ s: TimeInterval) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: s, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide(animated: true) }
        }
    }

    private func hide(animated: Bool) {
        timer?.invalidate()
        guard let p = panel else { return }
        panel = nil
        guard animated else { return p.orderOut(nil) }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.24
            c.timingFunction = CAMediaTimingFunction(name: .easeIn)
            p.animator().setFrame(p.frame.offsetBy(dx: p.frame.width + 40, dy: 0), display: true)
            p.animator().alphaValue = 0
        } completionHandler: { MainActor.assumeIsolated { p.orderOut(nil) } }
    }

    #if DEBUG
    var window: NSWindow? { panel }
    #endif
}

private final class ShotToastView: NSView, NSDraggingSource {
    var onHover: (Bool) -> Void = { _ in }
    var onDone: () -> Void = {}
    private let item: HistoryItem?
    private let badge = NSImageView()
    private let picture = NSView()
    private var down: NSPoint?

    init(image: CGImage, item: HistoryItem?) {
        self.item = item
        super.init(frame: .zero)
        wantsLayer = true
        picture.wantsLayer = true
        picture.autoresizingMask = [.width, .height]
        picture.layer?.contents = image
        picture.layer?.contentsGravity = .resizeAspectFill
        picture.layer?.cornerRadius = 11
        picture.layer?.cornerCurve = .continuous
        picture.layer?.masksToBounds = true
        picture.layer?.borderWidth = 1
        picture.layer?.borderColor = CGColor(gray: 1, alpha: 0.28)
        addSubview(picture)
        badge.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: L("Kopyalandı", "Copied"))?
            .withSymbolConfiguration(.init(pointSize: 22, weight: .semibold).applying(.init(paletteColors: [.black, .white])))
        badge.wantsLayer = true
        badge.isHidden = true
        addSubview(badge)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    func land() {
        badge.frame = CGRect(x: bounds.maxX - 32, y: 6, width: 26, height: 26)
        badge.isHidden = false
        badge.layer?.shadowOpacity = 0.4
        badge.layer?.shadowRadius = 4
        badge.layer?.shadowOffset = .zero
        let s = CASpringAnimation(keyPath: "transform.scale")
        s.fromValue = 0.3
        s.toValue = 1
        s.damping = 13
        s.stiffness = 320
        s.duration = s.settlingDuration
        badge.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        badge.layer?.position = CGPoint(x: badge.frame.midX, y: badge.frame.midY)
        badge.layer?.add(s, forKey: nil)
        window?.invalidateShadow()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }
    override func mouseDown(with event: NSEvent) { down = event.locationInWindow }
    override func mouseUp(with event: NSEvent) {
        guard down != nil else { return }
        down = nil
        onDone()
        if let item { Capture.shared.edit(item) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let d = down, let url = item?.url,
              hypot(event.locationInWindow.x - d.x, event.locationInWindow.y - d.y) > 4 else { return }
        down = nil
        let drag = NSDraggingItem(pasteboardWriter: url as NSURL)
        drag.setDraggingFrame(bounds, contents: NSImage(contentsOf: url))
        beginDraggingSession(with: [drag], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation != [] { onDone() }
    }
}

struct TextToast: View {
    let text: String
    let success: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: success ? "checkmark.circle.fill" : "text.magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
            Text(text)
                .font(.system(size: 13))
                .lineLimit(4)
                .frame(maxWidth: 280, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Color(white: 0.09).opacity(0.97), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
        .fixedSize()
    }
}
