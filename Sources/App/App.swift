import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var status: NSStatusItem!
    private var signals: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.mainMenu = Self.editMenu()
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.indices.contains(i + 1) {
            return DebugRender.run(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
        }
        if CommandLine.arguments.contains("--selftest") { return SelfTest.run() }
        #endif
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = Self.glyph()
        status.button?.setAccessibilityLabel(AppInfo.name)
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu

        watchSignals()
        HotKeys.shared.onPress = { [weak self] in self?.run($0) }
        HotKeys.shared.reload()
        _ = HistoryStore.shared
        ClipboardWatcher.shared.start()
        Updater.shared.start()

        if !Prefs.shared.welcomed || !ScreenGrabber.hasPermission {
            Prefs.shared.welcomed = true
            WelcomeWindow.show()
        }
    }

    /// Devralınan ⇧⌘3, ⇧⌘4 gibi kısayollar macOS'a geri döner.
    func applicationWillTerminate(_ notification: Notification) { SystemKeys.releaseAll() }

    /// `kill` ile kapatılınca da aynı temizlik yapılsın.
    private func watchSignals() {
        for s in [SIGTERM, SIGINT, SIGHUP] {
            signal(s, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: s, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }
    }

    /// Dock'ta görünmediği için, yeniden açılınca geçmişi göster.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { HistoryPanel.shared.show() }
        return false
    }

    private func run(_ action: HotKeyAction) {
        switch action {
        case .quick: Capture.shared.begin(.quick)
        case .draw: Capture.shared.begin(.draw)
        case .screen: Capture.shared.wholeScreen()
        case .text: Capture.shared.beginText()
        case .history: HistoryPanel.shared.toggle()
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let updater = Updater.shared
        if case .available(let v) = updater.state {
            menu.addItem(MenuItem(L("\(v) sürümüne güncelle", "Update to \(v)"), symbol: "arrow.down.circle.fill") {
                Task {
                    await updater.install()
                    if case .failed(let why) = updater.state { Toast.shared.show(text: why, success: false) }
                }
            })
            menu.addItem(.separator())
        } else if updater.state == .installing {
            let busy = NSMenuItem(title: L("Güncelleniyor…", "Updating…"), action: nil, keyEquivalent: "")
            menu.addItem(busy)
            menu.addItem(.separator())
        }
        for action in HotKeyAction.allCases {
            let item = MenuItem(action.title, symbol: action.symbol) { [weak self] in
                // Menü ekrandan çekilsin, görüntüye girmesin
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.run(action) }
            }
            item.show(Prefs.shared.hotKeys[action])
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let pause = MenuItem(L("Kopyaları kaydetmeyi duraklat", "Pause clipboard history"), symbol: "pause") { Prefs.shared.paused.toggle() }
        pause.state = Prefs.shared.paused ? .on : .off
        menu.addItem(pause)
        menu.addItem(MenuItem(L("Ayarlar…", "Settings…"), symbol: "gearshape") { SettingsWindow.show() })
        menu.addItem(MenuItem(L("Güncellemeleri denetle", "Check for updates"), symbol: "arrow.triangle.2.circlepath") {
            Task {
                await updater.check()
                switch updater.state {
                case .current: Toast.shared.show(text: L("Güncel: \(updater.version)", "Up to date: \(updater.version)"), success: true)
                case .available(let v): Toast.shared.show(text: L("\(v) hazır, menüden güncelle", "\(v) is ready, update from the menu"), success: true)
                case .failed(let why): Toast.shared.show(text: why, success: false)
                default: break
                }
            }
        })
        menu.addItem(.separator())
        menu.addItem(MenuItem(L("Çık", "Quit \(AppInfo.name)"), symbol: nil) { NSApp.terminate(nil) })
    }

    /// Menü çubuğu simgesi: kesik çizgili seçim ve onu çizen imleç
    static func glyph() -> NSImage {
        let i = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let l: CGFloat = 1.5, r: CGFloat = 14.1, b: CGFloat = 3.9, t: CGFloat = 16.5, c: CGFloat = 3
            let p = CGMutablePath()
            for (x, y, from) in [(r - c, t - c, 0), (l + c, t - c, 90), (l + c, b + c, 180)] as [(CGFloat, CGFloat, CGFloat)] {
                let a = from * .pi / 180
                p.move(to: CGPoint(x: x + c * cos(a), y: y + c * sin(a)))
                p.addArc(center: CGPoint(x: x, y: y), radius: c, startAngle: a, endAngle: a + .pi / 2, clockwise: false)
            }
            let mx = (l + r) / 2, my = (b + t) / 2
            p.move(to: CGPoint(x: mx - 0.9, y: t)); p.addLine(to: CGPoint(x: mx + 0.9, y: t))
            p.move(to: CGPoint(x: l, y: my - 0.9)); p.addLine(to: CGPoint(x: l, y: my + 0.9))
            ctx.setLineWidth(1.6)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setStrokeColor(.black)
            ctx.setFillColor(.black)
            ctx.addPath(p)
            ctx.strokePath()
            let arrow = CGMutablePath()
            arrow.addLines(between: [CGPoint(x: 7.6, y: 10.4), CGPoint(x: 16.6, y: 6.9), CGPoint(x: 12.5, y: 5.5), CGPoint(x: 11.1, y: 1.4)])
            arrow.closeSubpath()
            ctx.setLineWidth(1.4)
            ctx.addPath(arrow)
            ctx.drawPath(using: .fillStroke)
            return true
        }
        i.isTemplate = true
        return i
    }

    /// Menü görünmez ama ⌘C, ⌘V, ⌘Z gibi kısayollar metin alanlarında bununla çalışır.
    private static func editMenu() -> NSMenu {
        let main = NSMenu(), holder = NSMenuItem(), edit = NSMenu(title: L("Düzen", "Edit"))
        edit.addItem(withTitle: L("Geri Al", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L("Yinele", "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: L("Kes", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("Kopyala", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Yapıştır", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("Tümünü Seç", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: L("Kapat", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        holder.submenu = edit
        main.addItem(NSMenuItem())
        main.addItem(holder)
        return main
    }
}

final class MenuItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, symbol: String?, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }

    func show(_ combo: KeyCombo?) {
        guard let combo else { return }
        let m = Int(combo.mods)
        var flags: NSEvent.ModifierFlags = []
        if m & 256 != 0 { flags.insert(.command) }
        if m & 512 != 0 { flags.insert(.shift) }
        if m & 2048 != 0 { flags.insert(.option) }
        if m & 4096 != 0 { flags.insert(.control) }
        keyEquivalent = combo.code == 49 ? " " : KeyCombo.name(of: Int(combo.code)).lowercased()
        keyEquivalentModifierMask = flags
    }
}
