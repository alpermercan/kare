#if DEBUG
import AppKit

/// Uçtan uca sınama: APP_TEST_HOME=/tmp/x .build/debug/App --selftest
/// Gerçek ekranı dondurur, fare ve klavye olaylarını doğrudan pencereye verir.
@MainActor
enum SelfTest {
    private static var failures = 0

    /// APP_UPDATE_TEST: Tools/test-update.sh dosyalarının klasörü
    private static func updating(_ dir: URL) async {
        print("Güncelleme")
        check(Version("0.10.0")! > Version("0.9.9")! && Version("v1.0")! == Version("1.0.0")! && Version("1.0-beta") == nil, "sürüm karşılaştırma")
        let team = ProcessInfo.processInfo.environment["APP_TEAM"] ?? ""
        func run(_ name: String, _ version: String = "0.0.1") async -> (Updater, URL?, URL) {
            let home = dir.appendingPathComponent("kurulu-" + name)
            try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            let app = home.appendingPathComponent("Eski Ad.app")
            try? FileManager.default.copyItem(at: dir.appendingPathComponent("eski.app"), to: app)
            let u = Updater(feed: dir.appendingPathComponent(name + ".json"), version: version, app: app, team: team)
            await u.check()
            return (u, await u.install(relaunch: false), app)
        }
        let good = await run("iyi")
        check(good.1 != nil && FileManager.default.fileExists(atPath: good.1!.path) && !FileManager.default.fileExists(atPath: good.2.path), "imzalı yeni sürüm kuruldu, eskisi kalktı: \(good.1?.lastPathComponent ?? "-")")
        for (name, what) in [("bozuk", "içi değiştirilmiş paket"), ("sahte", "başka imzalı paket")] {
            let bad = await run(name)
            check(bad.1 == nil && FileManager.default.fileExists(atPath: bad.2.path), "\(what) reddedildi, eskisi yerinde: \(bad.0.state)")
        }
        let same = await run("iyi", "99.0.0")
        check(same.0.state == .current && same.1 == nil, "daha yeni değilse kurulmadı")
        let lost = await run("yok")
        check({ if case .failed = lost.0.state { return true } else { return false } }(), "bağlantı yoksa hata verdi: \(lost.0.state)")
    }

    static func run() {
        guard HistoryStore.testRoot != nil else { print("APP_TEST_HOME gerekli"); exit(2) }
        Task {
            if let d = ProcessInfo.processInfo.environment["APP_UPDATE_TEST"] {
                await updating(URL(fileURLWithPath: d))
                print(failures == 0 ? "TAMAM" : "\(failures) HATA")
                exit(failures == 0 ? 0 : 1)
            }
            do { try await all() } catch { print("HATA", error); failures += 1 }
            print(failures == 0 ? "TAMAM" : "\(failures) HATA")
            exit(failures == 0 ? 0 : 1)
        }
    }

    private static func check(_ ok: Bool, _ name: String) {
        print(ok ? "  ✓" : "  ✗", name)
        if !ok { failures += 1 }
    }

    private static func wait(_ s: Double = 5, _ until: () -> Bool) async throws {
        let end = Date().addingTimeInterval(s)
        while !until(), Date() < end { try await Task.sleep(for: .milliseconds(4)) }
    }

    private static func mouse(_ v: OverlayView, _ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1) {
        let e = NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x, y: v.bounds.height - p.y), modifierFlags: [], timestamp: 0,
                                   windowNumber: v.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        switch type {
        case .leftMouseDown: v.mouseDown(with: e)
        case .leftMouseDragged: v.mouseDragged(with: e)
        case .mouseMoved: v.mouseMoved(with: e)
        default: v.mouseUp(with: e)
        }
    }

    private static func drag(_ v: OverlayView, _ a: CGPoint, _ b: CGPoint) {
        mouse(v, .leftMouseDown, a)
        for i in 1...6 { let t = CGFloat(i) / 6; mouse(v, .leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)) }
        mouse(v, .leftMouseUp, b)
    }

    private static func key(_ v: OverlayView, _ s: String, code: UInt16 = 0, _ mods: NSEvent.ModifierFlags = []) {
        guard let w = v.window else { return }
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: w.windowNumber,
                                 context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!
        if mods.contains(.command) { if !w.performKeyEquivalent(with: e) { w.sendEvent(e) } } else { w.firstResponder?.keyDown(with: e) }
    }

    private static func open(_ mode: OverlayMode) async throws -> OverlayView {
        let t = Date()
        Capture.shared.begin(mode)
        try await wait { Capture.shared.testView != nil }
        guard let v = Capture.shared.testView else { throw CocoaError(.featureUnsupported) }
        print("  ekran açıldı: \(Int(Date().timeIntervalSince(t) * 1000)) ms")
        try await Task.sleep(for: .milliseconds(200))
        return v
    }

    private static func all() async throws {
        let store = HistoryStore.shared, board = Clipboard.board

        print("Hızlı seçim")
        var v = try await open(.quick)
        var before = board.changeCount
        var t = Date()
        drag(v, CGPoint(x: 200, y: 200), CGPoint(x: 700, y: 500))
        check(!Capture.shared.isActive, "bırakınca ekran hemen kapandı")
        try await wait { board.changeCount != before }
        print("  panoda: \(Int(Date().timeIntervalSince(t) * 1000)) ms")
        let png = board.data(forType: .png).flatMap { Images.decode($0) }
        check(png?.width == 1000 && png?.height == 600, "panodaki görüntü 1000 × 600 (\(png?.width ?? 0) × \(png?.height ?? 0))")
        let path = board.string(forType: .fileURL).flatMap { URL(string: $0) }?.path ?? ""
        check(FileManager.default.fileExists(atPath: path), "panodaki dosya diskte var")
        check(store.items.count == 1 && store.items[0].kind == .image, "geçmişe yazıldı")

        print("Tam ekran (↩)")
        v = try await open(.quick)
        before = board.changeCount
        t = Date()
        key(v, "\r", code: 36)
        try await wait { board.changeCount != before }
        print("  panoda: \(Int(Date().timeIntervalSince(t) * 1000)) ms")
        let full = board.data(forType: .png).flatMap { Images.decode($0) }
        let screen = NSScreen.screens[0]
        check(full?.width == Int(screen.frame.width * screen.backingScaleFactor), "bütün ekran alındı")

        print("Vazgeçme (⎋)")
        v = try await open(.draw)
        before = board.changeCount
        key(v, "\u{1b}", code: 53)
        check(!Capture.shared.isActive && board.changeCount == before, "pano değişmedi")

        print("Çizim")
        v = try await open(.draw)
        drag(v, CGPoint(x: 300, y: 200), CGPoint(x: 900, y: 600))
        check(Capture.shared.isActive && v.testBarFrame != nil, "araç çubuğu açıldı")
        check(v.bounds.contains(v.testBarFrame ?? .infinite), "araç çubuğu ekranın içinde")
        key(v, "r", code: 15)
        drag(v, CGPoint(x: 400, y: 300), CGPoint(x: 600, y: 400))
        check(v.testMarkups.count == 1 && v.testMarkups[0].tool == .rect, "kutu çizildi")
        key(v, "a")
        mouse(v, .leftMouseDown, CGPoint(x: 420, y: 500)); mouse(v, .leftMouseUp, CGPoint(x: 420, y: 500))
        check(v.testMarkups.count == 1, "boş tıklama çizim bırakmadı")
        key(v, "t", code: 17)
        mouse(v, .leftMouseDown, CGPoint(x: 420, y: 450)); mouse(v, .leftMouseUp, CGPoint(x: 420, y: 450))
        (v.window?.firstResponder as? NSTextView)?.insertText("Işıl çöğü", replacementRange: NSRange(location: NSNotFound, length: 0))
        key(v, "\r", code: 36)
        check(v.testMarkups.last?.text == "Işıl çöğü", "yazı eklendi")
        key(v, "n", code: 45)
        for x in [650, 700, 750] { mouse(v, .leftMouseDown, CGPoint(x: x, y: 350)); mouse(v, .leftMouseUp, CGPoint(x: x, y: 350)) }
        check(v.testMarkups.suffix(3).map(\.number) == [1, 2, 3], "numaralar sırayla arttı")
        key(v, "z", code: 6, .command)
        check(v.testMarkups.count == 4, "geri al")
        key(v, "z", code: 6, [.command, .shift])
        check(v.testMarkups.count == 5, "yinele")
        key(v, "v", code: 9)
        drag(v, CGPoint(x: 400, y: 350), CGPoint(x: 420, y: 360)) // kutunun kenarından taşı
        check(v.testMarkups[0].box.minX == 420, "çizim taşındı")
        drag(v, CGPoint(x: 900, y: 600), CGPoint(x: 1000, y: 650)) // köşeden büyüt
        check(v.testSelection == CGRect(x: 300, y: 200, width: 700, height: 450), "seçim köşeden büyüdü")
        before = board.changeCount
        key(v, "c", code: 8, .command)
        try await wait { board.changeCount != before }
        let drawn = board.data(forType: .png).flatMap { Images.decode($0) }
        check(drawn?.width == 1400 && drawn?.height == 900, "çizimli görüntü 1400 × 900")
        let red = drawn.map { pixel($0, 240, 320) } ?? (0, 0, 0)
        check(red.0 > 230 && red.1 < 90 && red.2 < 80, "kutunun kenarı kopyada kırmızı \(red)")

        print("Geçmişten yeniden çizme")
        let count = store.items.count
        Capture.shared.edit(store.items[0])
        try await wait { Capture.shared.testView != nil }
        v = Capture.shared.testView!
        before = board.changeCount
        key(v, "\r", code: 36)
        try await wait { board.changeCount != before }
        let again = board.data(forType: .png).flatMap { Images.decode($0) }
        check(again?.width == 1400 && again?.height == 900, "çözünürlük kaybolmadı (\(again?.width ?? 0) × \(again?.height ?? 0))")
        check(store.items.count == count + 1, "yeni kayıt oldu, aslı duruyor")

        try await textPicking()
        multiSelect()

        renaming()

        print("Pano geçmişi")
        ClipboardWatcher.shared.start()
        var n = store.items.count
        func external(_ text: String, _ type: String? = nil) async throws {
            board.clearContents()
            board.setString(text, forType: .string)
            if let type { board.setString("", forType: .init(type)) }
            try await Task.sleep(for: .milliseconds(1100))
        }
        try await external("dışarıdan kopya")
        check(store.items.count == n + 1 && store.items[0].text == "dışarıdan kopya", "kopyalanan yazı kaydedildi")
        n = store.items.count
        try await external("gizli-parola", "org.nspasteboard.ConcealedType")
        check(store.items.count == n, "parola işaretli kopya kaydedilmedi")
        try await external("dışarıdan kopya")
        check(store.items.count == n, "aynı yazı ikinci kez eklenmedi")

        print("Temizlik")
        store.addText("eski", app: nil, bundle: nil)
        store.addText("eski sabit", app: nil, bundle: nil)
        for i in store.items where i.text.hasPrefix("eski") { store.update(i.id) { $0.created = Date().addingTimeInterval(-91 * 86400) } }
        store.togglePin(store.items.first { $0.text == "eski sabit" }!.id)
        store.clean()
        check(!store.items.contains { $0.text == "eski" }, "90 günü geçen silindi")
        check(store.items.contains { $0.text == "eski sabit" }, "sabitlenen kaldı")

        try await wait(20) { !store.items.contains { $0.kind == .image && $0.text.isEmpty } }
        print("  OCR bekleyen: \(store.items.filter { $0.kind == .image && $0.text.isEmpty }.count)")
    }

    /// İki sütun ve bir tablo satırı içeren örnek sayfa; yazılar bilinen yerlerde durur.
    private static func page() -> CGImage {
        let size = CGSize(width: 1200, height: 700)
        let c = CGContext(data: nil, width: 2400, height: 1400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(.white)
        c.fill(CGRect(x: 0, y: 0, width: 2400, height: 1400))
        c.translateBy(x: 0, y: 1400)
        c.scaleBy(x: 2, y: -2)
        let old = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        func put(_ s: String, _ x: CGFloat, _ y: CGFloat, _ f: CGFloat = 15) {
            (s as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: f), .foregroundColor: NSColor.black])
        }
        put("Toplantı yarın saat 14.00'te", 80, 100); put("başlıyor, sunumu akşam", 80, 122); put("göndereceğim.", 80, 144)
        put("Kargo ücreti alıcıya aittir,", 620, 100); put("iade süresi on dört gündür.", 620, 122)
        put("Işıl Öztürk", 80, 400); put("₺1.575,00", 420, 400); put("Ödendi", 620, 400)
        put("Çağla Güneş", 80, 440); put("₺2.325,00", 420, 440); put("Bekliyor", 620, 440)
        put("küçük yazı da okunmalı", 80, 600, 10.5)
        NSGraphicsContext.current = old
        _ = size
        return c.makeImage()!
    }

    private static func textPicking() async throws {
        print("Yazı seçme")
        let store = HistoryStore.shared, board = Clipboard.board, img = page()
        guard let item = store.addImage(img, png: Images.png(img, scale: 2)!, app: nil, bundle: nil) else { return check(false, "örnek sayfa") }
        func open() async throws -> (TextPickView, (CGFloat, CGFloat) -> CGPoint) {
            let t = Date()
            Capture.shared.edit(item, picking: true)
            try await wait { Capture.shared.testPicker?.content != nil }
            guard let v = Capture.shared.testPicker else { throw CocoaError(.featureUnsupported) }
            print("  yazılar hazır: \(Int(Date().timeIntervalSince(t) * 1000)) ms")
            let f = v.testFrame
            return (v, { CGPoint(x: f.minX + $0 / 1200 * f.width, y: f.minY + $1 / 700 * f.height) })
        }
        func press(_ v: TextPickView, _ a: CGPoint, _ b: CGPoint?, clicks: Int = 1) {
            func ev(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
                NSEvent.mouseEvent(with: t, location: CGPoint(x: p.x, y: v.bounds.height - p.y), modifierFlags: [], timestamp: 0,
                                   windowNumber: v.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
            }
            v.mouseDown(with: ev(.leftMouseDown, a))
            if let b { v.mouseDragged(with: ev(.leftMouseDragged, b)) }
            v.mouseUp(with: ev(.leftMouseUp, b ?? a))
        }
        func text(_ v: TextPickView) -> String { v.content!.text(v.selection) }

        let (v, at) = try await open()
        press(v, at(81, 109), at(400, 153))
        check(text(v) == "Toplantı yarın saat 14.00'te\nbaşlıyor, sunumu akşam\ngöndereceğim.", "paragraf aktı, yan sütun karışmadı: \(text(v).debugDescription)")
        press(v, at(110, 131), nil, clicks: 2)
        check(text(v) == "başlıyor,", "çift tık kelime: \(text(v))")
        press(v, at(700, 131), nil, clicks: 3)
        check(text(v) == "iade süresi on dört gündür.", "üç tık satır: \(text(v))")
        press(v, at(60, 380), at(720, 470))
        // OCR tek harf yanılabilir; sınanan şey satır ve sütunların yeri
        check(close(text(v), "Işıl Öztürk\t₺1.575,00\tÖdendi\nÇağla Güneş\t₺2.325,00\tBekliyor"), "tablo sütunlarıyla geldi: \(text(v).debugDescription)")
        press(v, at(60, 590), at(300, 625))
        check(text(v) == "küçük yazı da okunmalı", "küçük yazı okundu: \(text(v))")
        press(v, at(110, 131), nil, clicks: 2)
        let before = board.changeCount
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                 characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        v.keyDown(with: e)
        check(board.changeCount != before && board.string(forType: .string) == "başlıyor," && !Capture.shared.isActive, "↩ kopyaladı ve kapattı")
        check(store.items.first?.text == "başlıyor,", "geçmişe yazıldı")
    }

    /// Sekme ve satır sonları birebir, en çok iki harf farklı
    private static func close(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        guard x.count == y.count else { return false }
        let diff = zip(x, y).filter { $0 != $1 }
        return diff.count <= 2 && !diff.contains { "\t\n".contains($0.0) || "\t\n".contains($0.1) }
    }

    /// Uygulamanın adı değişince resimler yeni klasöre geçmeli, hiçbiri ezilmemeli.
    private static func renaming() {
        print("Ad değişikliği")
        let fm = FileManager.default, root = AppInfo.testRoot!.appendingPathComponent("ad")
        let old = root.appendingPathComponent("Eski"), new = root.appendingPathComponent("Yeni")
        func put(_ dir: URL, _ name: String, _ text: String) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: dir.appendingPathComponent(name))
        }
        func read(_ dir: URL, _ name: String) -> String? { try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8) }
        put(old, "a.png", "a")
        AppInfo.move(old, into: new)
        check(read(new, "a.png") == "a" && !fm.fileExists(atPath: old.path), "klasör yeni ada taşındı")
        put(old, "a.png", "farklı"); put(old, "b.png", "b")
        AppInfo.move(old, into: new)
        check(read(new, "a.png") == "a" && read(new, "b.png") == "b" && read(old, "a.png") == "farklı", "aynı adlı dosya ezilmedi, kaybolmadı")
        let d = UserDefaults(suiteName: AppInfo.id + ".test")!
        d.removePersistentDomain(forName: AppInfo.id + ".test")
        let first = AppInfo.picturesFolder(in: root, name: "Kare", defaults: d)
        put(first, "c.png", "c")
        let second = AppInfo.picturesFolder(in: root, name: "Yepyeni Ad", defaults: d)
        check(read(second, "c.png") == "c" && !fm.fileExists(atPath: first.path), "ad değişince resimler peşinden geldi")
        check(AppInfo.picturesFolder(in: root, name: "Yepyeni Ad", defaults: d).path == second.path && read(second, "c.png") == "c", "aynı adla açılınca yerinde kaldı")
        d.removePersistentDomain(forName: AppInfo.id + ".test")
        let store = HistoryStore.shared
        check(store.items.filter { $0.kind == .image }.allSatisfy { !($0.file ?? "").contains("/") }, "geçmiş dosyaları klasörden bağımsız kaydediyor")
    }

    private static func multiSelect() {
        print("Çoklu seçim")
        let m = HistoryModel(), board = Clipboard.board
        m.rebuild()
        let images = m.results.filter { $0.kind == .image }
        m.toggle(images[0]); m.toggle(images[2])
        check(m.picked.count == 2, "⌘ ile iki görüntü seçildi")
        check(Set(m.dragItems(from: images[0]).map(\.id)) == m.picked, "seçiliyi sürükleyince hepsi gidiyor")
        check(m.dragItems(from: images[1]).map(\.id) == [images[1].id], "seçili olmayanı sürükleyince yalnız o gidiyor")
        let writers = m.dragItems(from: images[0]).compactMap(CardMouseView.writer)
        check(writers.count == 2 && writers.allSatisfy { ($0 as? NSURL)?.isFileURL == true }, "sürüklenenler gerçek dosya")
        m.staysOpen = true
        m.copyPicked()
        let urls = board.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        check(urls.count == 2 && urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "toplu kopyada iki dosya var")
        m.selected = m.results[0].id
        m.extend(to: m.results[3])
        check(m.picked.count == 4, "⇧ ile aralık seçildi")
        m.clearPicked()
        HistoryPanel.shared.show()
        HistoryPanel.shared.dragBegan()
        check(HistoryPanel.shared.ignoresMouseEvents && HistoryPanel.shared.model.staysOpen, "sürüklerken fare arkaya geçiyor")
        HistoryPanel.shared.dragEnded(sent: true)
        check(HistoryPanel.shared.isVisible && !HistoryPanel.shared.ignoresMouseEvents, "bıraktıktan sonra panel açık")
        HistoryPanel.shared.hide()
        check(!HistoryPanel.shared.model.staysOpen, "kapanınca eski hâline döndü")
    }

    private static func pixel(_ i: CGImage, _ x: Int, _ y: Int) -> (Int, Int, Int) {
        var b = [UInt8](repeating: 0, count: 4)
        let c = CGContext(data: &b, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(i, in: CGRect(x: -x, y: y - i.height + 1, width: i.width, height: i.height))
        return (Int(b[0]), Int(b[1]), Int(b[2]))
    }
}
#endif
