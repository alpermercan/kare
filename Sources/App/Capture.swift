import AppKit
import UniformTypeIdentifiers

/// Kısayoldan panoya kadar olan akış
@MainActor
final class Capture {
    static let shared = Capture()
    private var overlays: [OverlayWindow] = []
    private var starting = false
    var isActive: Bool { !overlays.isEmpty }

    func begin(_ mode: OverlayMode) {
        guard !starting else { return }
        if isActive { return close() } // aynı kısayol ikinci kez: vazgeç
        guard ScreenGrabber.hasPermission else { return WelcomeWindow.show() }
        HistoryPanel.shared.stepAside()
        starting = true
        Task {
            defer { starting = false }
            do {
                let frozen = try await ScreenGrabber.freeze()
                for f in frozen {
                    let view = OverlayView(frame: f.screen.frame, image: f.image, windows: f.windows, mode: mode)
                    view.onPickText = { self.pickText(in: f.image, frame: nil, on: f.screen, windows: f.windows) }
                    present(view, on: f.screen)
                }
                focusUnderMouse()
            } catch {
                NSLog("\(AppInfo.name): ekran okunamadı: \(error)")
                close()
                WelcomeWindow.show()
            }
        }
    }

    /// Seçim açmadan, farenin bulunduğu ekranın tamamı
    func wholeScreen() {
        guard !starting, !isActive else { return }
        guard ScreenGrabber.hasPermission else { return WelcomeWindow.show() }
        HistoryPanel.shared.stepAside()
        starting = true
        Task {
            defer { starting = false }
            guard let f = try? await ScreenGrabber.freeze(only: .underMouse).first else { return NSSound.beep() }
            let front = NSWorkspace.shared.frontmostApplication
            deliver(OverlayResult(image: f.image, scale: f.screen.backingScaleFactor, screenFrame: f.screen.frame,
                                  app: front?.localizedName, bundle: front?.bundleIdentifier, action: .copy))
        }
    }

    /// Geçmişteki bir görüntüyü çizim için açar; sonuç yeni kayıt olur, aslı durur.
    func edit(_ item: HistoryItem, picking: Bool = false) {
        guard !isActive, let url = item.url, let image = Images.load(url) else { return NSSound.beep() }
        HistoryPanel.shared.stepAside()
        let screen = NSScreen.underMouse
        let area = CGRect(x: 0, y: 0, width: screen.frame.width, height: screen.frame.height).insetBy(dx: 70, dy: 90)
        let k = min(area.width / CGFloat(image.width), area.height / CGFloat(image.height), 1 / screen.backingScaleFactor)
        let size = CGSize(width: CGFloat(image.width) * k, height: CGFloat(image.height) * k)
        let frame = CGRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2 - 14).rounded(),
                           width: size.width, height: size.height)
        if picking { return pickText(in: image, frame: frame, on: screen, windows: []) }
        let view = OverlayView(frame: screen.frame, image: image, imageFrame: frame, windows: [], mode: .draw)
        view.onPickText = { [weak self] in self?.pickText(in: image, frame: frame, on: screen, windows: []) }
        present(view, on: screen)
        focusUnderMouse()
    }

    /// Farenin bulunduğu ekrandaki yazıları seçilebilir yapar.
    func beginText() {
        guard !starting else { return }
        if isActive { return close() }
        guard ScreenGrabber.hasPermission else { return WelcomeWindow.show() }
        HistoryPanel.shared.stepAside()
        starting = true
        Task {
            defer { starting = false }
            guard let f = try? await ScreenGrabber.freeze(only: .underMouse).first else { return NSSound.beep() }
            pickText(in: f.image, frame: nil, on: f.screen, windows: f.windows)
        }
    }

    private func pickText(in image: CGImage, frame: CGRect?, on screen: NSScreen, windows: [FrozenScreen.Window]) {
        close()
        let view = TextPickView(frame: screen.frame, image: image, imageFrame: frame)
        let w = OverlayWindow(screen: screen)
        w.contentView = view
        view.onFinish = { [weak self] text, at in
            self?.close()
            guard let text else { return }
            let source = windows.first { $0.frame.contains(at) }
            Clipboard.put(text: text)
            HistoryStore.shared.addText(text, app: source?.app, bundle: source?.bundle)
            Toast.shared.show(text: text, success: true)
        }
        overlays = [w]
        HistoryStore.testRoot == nil ? w.orderFrontRegardless() : w.orderQuietly()
        w.makeKey()
        w.makeFirstResponder(view)
        Task { [weak self, weak view] in
            guard let view, await view.load() == false, view.window?.isVisible == true else { return }
            self?.close()
            Toast.shared.show(text: L("Yazı bulunamadı", "No text found"), success: false)
        }
    }

    #if DEBUG
    var testPicker: TextPickView? { overlays.first?.contentView as? TextPickView }
    var testView: OverlayView? { overlays.first?.contentView as? OverlayView }
    #endif

    private func present(_ view: OverlayView, on screen: NSScreen) {
        let w = OverlayWindow(screen: screen)
        w.contentView = view
        view.onFinish = { [weak self] result in
            self?.close()
            if let result { self?.deliver(result) }
        }
        view.onEngage = { [weak self, weak w] in // seçim bir ekranda başladı: ötekiler kapansın
            guard let self else { return }
            for other in overlays where other !== w { other.orderOut(nil) }
            overlays.removeAll { $0 !== w }
        }
        overlays.append(w)
        HistoryStore.testRoot == nil ? w.orderFrontRegardless() : w.orderQuietly()
        view.fadeIn()
    }

    private func focusUnderMouse() {
        let screen = NSScreen.underMouse
        let w = overlays.first { $0.frame == screen.frame } ?? overlays.first
        w?.makeKey()
        w?.makeFirstResponder(w?.contentView)
        NSCursor.crosshair.set()
    }

    private func close() {
        overlays.forEach { $0.orderOut(nil) }
        overlays = []
        NSCursor.arrow.set()
    }

    private func deliver(_ r: OverlayResult) {
        if Prefs.shared.sound { Sound.shutter?.play() }
        Task {
            let png = await Task.detached(priority: .userInitiated) { Images.png(r.image, scale: r.scale) }.value
            guard let png else { return NSSound.beep() }
            let item = HistoryStore.shared.addImage(r.image, png: png, app: r.app, bundle: r.bundle)
            Clipboard.put(png: png, file: item?.url)
            if Prefs.shared.showToast, r.action == .copy {
                Toast.shared.show(image: r.image, from: r.screenFrame, item: item)
            }
            if r.action == .save { saveAs(png, name: item?.file ?? HistoryStore.fileName(Date())) }
        }
    }

    private func saveAs(_ png: Data, name: String) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [.png]
        panel.begin { answer in
            guard answer == .OK, let url = panel.url else { return }
            do { try png.write(to: url) } catch { NSApp.presentError(error) }
        }
    }
}

enum Sound {
    static let shutter = NSSound(contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif", byReference: true)
}
