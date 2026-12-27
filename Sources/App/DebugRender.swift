#if DEBUG
import AppKit
import SwiftUI
import ScreenCaptureKit

/// Görsel denetim: pencereleri örnek veriyle açıp PNG'ye yazar.
/// APP_TEST_HOME=/tmp/x .build/debug/App --render /tmp/cikti [örnek görüntüler]
@MainActor
enum DebugRender {
    static weak var recorder: ShortcutRecorder?

    static func run(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let samples = CommandLine.arguments.drop { $0 != "--render" }.dropFirst(2).map { URL(fileURLWithPath: $0) }
        Task {
            do { try await render(dir, samples) } catch { print("hata: \(error)") }
            NSApp.terminate(nil)
        }
    }

    private static func render(_ dir: URL, _ samples: [URL]) async throws {
        guard HistoryStore.testRoot != nil else { return print("APP_TEST_HOME gerekli") }
        let store = HistoryStore.shared
        let images = samples.compactMap { Images.load($0) }
        let bundles = [("Safari", "com.apple.Safari"), ("Terminal", "com.apple.Terminal"), ("Notes", "com.apple.Notes")]
        if store.items.isEmpty {
            for (i, img) in images.enumerated() {
                let b = bundles[i % 3]
                store.addImage(img, png: Images.png(img, scale: 2)!, date: Date().addingTimeInterval(-Double(i * i) * 5400 - 60), app: b.0, bundle: b.1)
            }
            store.addText("Merhaba, toplantıyı yarın 14.00'e alabilir miyiz? Sunumun son hâlini akşam gönderirim.", app: "Notes", bundle: "com.apple.Notes")
            store.addText("#0A84FF", app: "Safari", bundle: "com.apple.Safari")
            store.addText("git log --oneline --graph --decorate -20", app: "Terminal", bundle: "com.apple.Terminal")
            store.togglePin(store.items[3].id)
            try await Task.sleep(for: .seconds(4))
        }

        // Çizim yüzeyi
        let screen = NSScreen.main!
        let base = images[0]
        let f = CGRect(origin: .zero, size: screen.frame.size)
        let view = OverlayView(frame: screen.frame, image: base, windows: [], mode: .draw)
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x / 1512 * f.width, y: y / 982 * f.height) }
        let s = CGRect(origin: at(208, 72), size: CGSize(width: f.width * 0.855, height: f.height * 0.41))
        view.loadSample(s, [
            Markup(tool: .redact, points: [at(280, 86), at(376, 109)], color: 0, size: 0),
            Markup(tool: .redact, points: [at(280, 146), at(376, 169)], color: 0, size: 0),
            Markup(tool: .redact, points: [at(280, 206), at(376, 229)], color: 0, size: 0),
            Markup(tool: .rect, points: [at(1334, 260), at(1494, 296)], color: 0, size: 1),
            Markup(tool: .arrow, points: [at(1040, 372), at(1322, 292)], color: 0, size: 1),
            Markup(tool: .text, points: [at(838, 356)], color: 0, size: 1, text: "Bu ödeme gecikti"),
            Markup(tool: .marker, points: [at(1356, 397), at(1420, 397)], color: 1, size: 1),
            Markup(tool: .step, points: [at(400, 337)], color: 3, size: 0, number: 1),
            Markup(tool: .step, points: [at(400, 397)], color: 3, size: 0, number: 2),
        ])
        let w = OverlayWindow(screen: screen)
        w.contentView = view
        w.orderQuietly()
        try await snap(w, dir, "cizim")
        w.orderOut(nil)
        if let out = view.exportSample() { try Images.png(out, scale: 2)!.write(to: dir.appendingPathComponent("disa-aktarim.png")) }

        // Yazı seçme
        let picker = TextPickView(frame: screen.frame, image: base)
        w.contentView = picker
        w.orderQuietly()
        _ = await picker.load()
        let c = picker.content!
        picker.testSelect(c.marquee(CGRect(x: f.width * 0.14, y: f.height * 0.3, width: f.width * 0.86, height: f.height * 0.2)))
        try await snap(w, dir, "yazi-secme")
        w.orderOut(nil)

        // Geçmiş
        let h = HistoryPanel.shared
        h.show()
        try await Task.sleep(for: .seconds(1))
        try await snap(h, dir, "gecmis")
        for i in [1, 3, 5] { h.model.toggle(h.model.results[i]) }
        h.model.staysOpen = true
        try await snap(h, dir, "coklu-secim")
        h.model.clearPicked()
        h.model.staysOpen = false
        h.model.selected = h.model.results.first { $0.kind == .image }?.id
        h.model.previewing = true
        try await Task.sleep(for: .seconds(0.6))
        try await snap(h, dir, "onizleme")
        h.model.previewing = false
        NSApp.appearance = NSAppearance(named: .aqua)
        try await snap(h, dir, "gecmis-acik")
        NSApp.appearance = nil
        h.model.query = "sube karsilastirma"
        try await snap(h, dir, "arama")
        h.hide()

        SettingsWindow.show()
        try await snap(SettingsWindow.current!, dir, "ayarlar")
        recorder?.hovered = .quick
        try await snap(SettingsWindow.current!, dir, "ayarlar-uzerinde")
        NSApp.appearance = NSAppearance(named: .aqua)
        try await snap(SettingsWindow.current!, dir, "ayarlar-acik")
        NSApp.appearance = nil
        recorder?.preview([55, 56], for: .draw)
        try await snap(SettingsWindow.current!, dir, "ayarlar-kayit")
        for (t, n) in [(SettingsTab.history, "ayarlar-gecmis"), (.general, "ayarlar-genel")] {
            SettingsNav.shared.tab = t
            try await snap(SettingsWindow.current!, dir, n)
        }
        SettingsWindow.current?.close()
        WelcomeWindow.show()
        try await snap(WelcomeWindow.current!, dir, "ilk-acilis")
        WelcomeWindow.current?.close()

        Toast.shared.show(image: images[1], from: CGRect(x: 300, y: 300, width: 600, height: 400), item: nil)
        try await Task.sleep(for: .seconds(0.9))
        try await snap(Toast.shared.window!, dir, "bildirim", wait: 0)
        Toast.shared.show(text: "Ödeme vadesi 15 gün olarak güncellendi.\nŞartname ektedir.", success: true)
        try await Task.sleep(for: .seconds(0.5))
        try await snap(Toast.shared.window!, dir, "bildirim-yazi", wait: 0)

        print("OCR:", store.items.filter { $0.kind == .image }.map { $0.text.prefix(50).replacingOccurrences(of: "\n", with: " | ") })
    }

    private static func snap(_ w: NSWindow, _ dir: URL, _ name: String, wait: Double = 0.7) async throws {
        try await Task.sleep(for: .seconds(wait))
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let sw = content.windows.first(where: { $0.windowID == CGWindowID(w.windowNumber) }) else { return print("pencere yok: \(name)") }
        let c = SCStreamConfiguration()
        c.width = Int(w.frame.width * 2)
        c.height = Int(w.frame.height * 2)
        c.showsCursor = false
        let img = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: sw), configuration: c)
        try Images.png(img, scale: 2)!.write(to: dir.appendingPathComponent(name + ".png"))
        print("yazıldı: \(name)")
    }
}
#endif
