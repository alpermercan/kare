import AppKit
import SQLite3
import ImageIO
import UniformTypeIdentifiers

struct HistoryItem: Identifiable, Equatable {
    enum Kind: Int { case image = 0, text = 1 }
    let id: String
    let kind: Kind
    var created: Date
    var file: String?
    var width = 0
    var height = 0
    var app: String?
    var bundle: String?
    /// Metin kaydında metnin kendisi, görüntüde OCR sonucu
    var text: String = ""
    var pinned = false
    /// Elle içeri alınanlar otomatik temizliğe girmez
    var keep = false
    var searchKey = ""

    var url: URL? { file.map { HistoryStore.imageFolder.appendingPathComponent($0) } }
    var aspect: CGFloat { height > 0 ? CGFloat(width) / CGFloat(height) : 1.4 }
}

/// Geçmiş: görüntüler ~/Pictures/<ad> içinde sıradan PNG dosyaları,
/// dizin ise Application Support altında küçük bir SQLite dosyası.
@MainActor
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()
    @Published private(set) var items: [HistoryItem] = []

    nonisolated static var testRoot: URL? { AppInfo.testRoot }
    nonisolated static var imageFolder: URL { AppInfo.pictures }
    nonisolated static let thumbFolder: URL = {
        let u = AppInfo.support.appendingPathComponent("thumbs")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    private var db: OpaquePointer?
    private var cleanTimer: Timer?

    private init() {
        sqlite3_open(AppInfo.support.appendingPathComponent("gecmis.sqlite").path, &db)
        exec("PRAGMA journal_mode=WAL")
        exec("""
        CREATE TABLE IF NOT EXISTS items(id TEXT PRIMARY KEY, kind INTEGER, created REAL, file TEXT, w INTEGER,
        h INTEGER, app TEXT, bundle TEXT, text TEXT, pinned INTEGER, keep INTEGER)
        """)
        load()
        clean()
        cleanTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.clean() }
        }
    }

    // MARK: Ekleme

    /// PNG'yi yazar ve kaydı ekler. OCR arkadan gelir.
    @discardableResult
    func addImage(_ image: CGImage, png: Data, date: Date = Date(), app: String?, bundle: String?,
                  keep: Bool = false) -> HistoryItem? {
        let name = Self.fileName(date)
        let url = Self.imageFolder.appendingPathComponent(name)
        do { try png.write(to: url, options: .atomic) } catch {
            NSLog("\(AppInfo.name): görüntü yazılamadı: \(error)")
            return nil
        }
        let item = HistoryItem(id: UUID().uuidString, kind: .image, created: date, file: name, width: image.width,
                               height: image.height, app: app, bundle: bundle, keep: keep)
        insert(item)
        Thumbs.make(for: item, from: image)
        readText(of: item.id, in: image)
        return item
    }

    func addText(_ text: String, app: String?, bundle: String?) {
        if let i = items.firstIndex(where: { $0.kind == .text && $0.text == text }) {
            items[i].created = Date() // aynı metin yeniden kopyalandıysa öne al
            save(items[i])
            let moved = items.remove(at: i)
            items.insert(moved, at: 0)
            return
        }
        insert(HistoryItem(id: UUID().uuidString, kind: .text, created: Date(), app: app, bundle: bundle, text: text))
    }

    private func insert(_ item: HistoryItem) {
        var item = item
        item.searchKey = Self.fold(item.text + " " + (item.app ?? ""))
        let at = items.firstIndex { $0.created <= item.created } ?? items.count
        items.insert(item, at: at)
        save(item)
    }

    private func readText(of id: String, in image: CGImage) {
        Task {
            let text = await OCR.read(image)
            guard !text.isEmpty else { return }
            update(id) { $0.text = text }
        }
    }

    // MARK: Değiştirme

    func update(_ id: String, _ change: (inout HistoryItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
        items[i].searchKey = Self.fold(items[i].text + " " + (items[i].app ?? ""))
        save(items[i])
    }

    func togglePin(_ id: String) { update(id) { $0.pinned.toggle() } }

    func delete(_ ids: Set<String>) {
        for item in items where ids.contains(item.id) {
            if let url = item.url { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
            try? FileManager.default.removeItem(at: Thumbs.url(item.id))
            run("DELETE FROM items WHERE id=?") { sqlite3_bind_text($0, 1, item.id, -1, Self.transient) }
        }
        items.removeAll { ids.contains($0.id) }
    }

    /// Süresi dolanları kaldırır; görüntü dosyaları Çöp Sepeti'ne gider.
    func clean() {
        let days = Prefs.shared.retentionDays
        guard days > 0 else { return }
        let limit = Date().addingTimeInterval(-Double(days) * 86400)
        let old = items.filter { !$0.pinned && !$0.keep && $0.created < limit }.map(\.id)
        if !old.isEmpty { delete(Set(old)) }
    }

    // MARK: Arama

    enum Filter: CaseIterable { case all, images, texts, pinned }

    func search(_ query: String, filter: Filter) -> [HistoryItem] {
        let words = Self.fold(query).split(separator: " ").map(String.init)
        return items.filter { item in
            switch filter {
            case .all: break
            case .images: guard item.kind == .image else { return false }
            case .texts: guard item.kind == .text else { return false }
            case .pinned: guard item.pinned else { return false }
            }
            return words.allSatisfy { item.searchKey.contains($0) }
        }
    }

    /// "Işık", "ışık" ve "isik" aynı şeyi bulsun.
    nonisolated static func fold(_ s: String) -> String {
        s.lowercased(with: Locale(identifier: "tr_TR"))
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "ı", with: "i")
    }

    // MARK: Masaüstünden alma

    nonisolated static func desktopScreenshots() -> [URL] {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: desktop, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles)) ?? []
        return files.filter { url in
            guard ["png", "jpg", "jpeg", "heic"].contains(url.pathExtension.lowercased()) else { return false }
            return getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) >= 0
        }
    }

    /// Dosyaları geçmişe taşır. Dosya adı ve biçimi korunur; dönen sayı taşınanlardır.
    func importFiles(_ urls: [URL], progress: @escaping (Int) -> Void) async -> Int {
        var moved = 0
        for url in urls {
            let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            guard let image = await Task.detached(priority: .utility, operation: { Images.load(url) }).value else { continue }
            var name = url.lastPathComponent
            if FileManager.default.fileExists(atPath: Self.imageFolder.appendingPathComponent(name).path) {
                name = UUID().uuidString.prefix(8) + " " + name
            }
            do { try FileManager.default.moveItem(at: url, to: Self.imageFolder.appendingPathComponent(name)) }
            catch { continue }
            let item = HistoryItem(id: UUID().uuidString, kind: .image, created: date, file: name,
                                   width: image.width, height: image.height, keep: true)
            insert(item)
            Thumbs.make(for: item, from: image)
            let text = await OCR.read(image)
            if !text.isEmpty { update(item.id) { $0.text = text } }
            moved += 1
            progress(moved)
        }
        return moved
    }

    // MARK: SQLite

    private nonisolated static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func exec(_ sql: String) {
        if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK { NSLog("\(AppInfo.name): \(String(cString: sqlite3_errmsg(db)))") }
    }

    private func run(_ sql: String, bind: (OpaquePointer?) -> Void) {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return }
        bind(st)
        if sqlite3_step(st) != SQLITE_DONE { NSLog("\(AppInfo.name): \(String(cString: sqlite3_errmsg(db)))") }
        sqlite3_finalize(st)
    }

    private func save(_ item: HistoryItem) {
        run("INSERT OR REPLACE INTO items VALUES(?,?,?,?,?,?,?,?,?,?,?)") { st in
            func text(_ i: Int32, _ s: String?) {
                if let s { sqlite3_bind_text(st, i, s, -1, Self.transient) } else { sqlite3_bind_null(st, i) }
            }
            text(1, item.id)
            sqlite3_bind_int(st, 2, Int32(item.kind.rawValue))
            sqlite3_bind_double(st, 3, item.created.timeIntervalSince1970)
            text(4, item.file)
            sqlite3_bind_int(st, 5, Int32(item.width))
            sqlite3_bind_int(st, 6, Int32(item.height))
            text(7, item.app)
            text(8, item.bundle)
            text(9, item.text)
            sqlite3_bind_int(st, 10, item.pinned ? 1 : 0)
            sqlite3_bind_int(st, 11, item.keep ? 1 : 0)
        }
    }

    private func load() {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT * FROM items ORDER BY created DESC", -1, &st, nil) == SQLITE_OK else { return }
        func text(_ i: Int32) -> String? { sqlite3_column_text(st, i).map { String(cString: $0) } }
        while sqlite3_step(st) == SQLITE_ROW {
            var item = HistoryItem(
                id: text(0) ?? "", kind: .init(rawValue: Int(sqlite3_column_int(st, 1))) ?? .image,
                created: Date(timeIntervalSince1970: sqlite3_column_double(st, 2)), file: text(3),
                width: Int(sqlite3_column_int(st, 4)), height: Int(sqlite3_column_int(st, 5)),
                app: text(6), bundle: text(7), text: text(8) ?? "",
                pinned: sqlite3_column_int(st, 9) == 1, keep: sqlite3_column_int(st, 10) == 1)
            item.searchKey = Self.fold(item.text + " " + (item.app ?? ""))
            items.append(item)
        }
        sqlite3_finalize(st)
    }

    static func fileName(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let base = AppInfo.name + " " + f.string(from: date)
        var name = base + ".png"
        var n = 2
        while FileManager.default.fileExists(atPath: imageFolder.appendingPathComponent(name).path) {
            name = "\(base) (\(n)).png"
            n += 1
        }
        return name
    }
}

enum Images {
    static func load(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func decode(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// Retina görüntü başka uygulamada iki kat büyük açılmasın diye çözünürlüğü de yazar.
    static func png(_ image: CGImage, scale: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        let dpi = 72 * scale
        CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}

/// Geçmiş ızgarası için küçük resimler.
enum Thumbs {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 240
        return c
    }()
    private static let queue = DispatchQueue(label: "thumbs", qos: .userInitiated)

    static func url(_ id: String) -> URL { HistoryStore.thumbFolder.appendingPathComponent(id + ".jpg") }
    static func cached(_ id: String) -> NSImage? { cache.object(forKey: id as NSString) }

    static func make(for item: HistoryItem, from image: CGImage) {
        queue.async { _ = write(item.id, image) }
    }

    static func load(_ item: HistoryItem) async -> NSImage? {
        if let c = cached(item.id) { return c }
        return await withCheckedContinuation { done in
            queue.async {
                if let c = cached(item.id) { return done.resume(returning: c) }
                if let img = Images.load(url(item.id)) { return done.resume(returning: store(item.id, img)) }
                guard let src = item.url, let full = Images.load(src) else { return done.resume(returning: nil) }
                done.resume(returning: write(item.id, full))
            }
        }
    }

    private static func write(_ id: String, _ image: CGImage) -> NSImage? {
        // Kartlar en çok ~170 pt yüksek; uzun kenar değil yükseklik belirleyici.
        let k = min(1, max(360 / CGFloat(image.height), 480 / CGFloat(image.width)))
        let w = max(1, Int(CGFloat(image.width) * k)), h = max(1, Int(CGFloat(image.height) * k))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let small = ctx.makeImage() else { return nil }
        if let dest = CGImageDestinationCreateWithURL(url(id) as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, small, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
            CGImageDestinationFinalize(dest)
        }
        return store(id, small)
    }

    private static func store(_ id: String, _ image: CGImage) -> NSImage {
        let n = NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))
        cache.setObject(n, forKey: id as NSString)
        return n
    }
}
