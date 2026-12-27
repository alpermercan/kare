import Foundation

/// Ad ve klasörler tek yerden. Ad değişebilir, kimlik değişmez.
enum AppInfo {
    /// app.env içindeki ad; derlemede Info.plist'e yazılır
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? ProcessInfo.processInfo.processName
    static let id = "com.alpermercan.kare"

    /// Sınamalar gerçek geçmişe ve panoya dokunmasın diye ayrı kök klasör
    static let testRoot = ProcessInfo.processInfo.environment["APP_TEST_HOME"].map { URL(fileURLWithPath: $0) }

    /// Kullanıcının gördüğü resim klasörü: ~/Pictures/<ad>
    static let pictures = picturesFolder(in: root(.picturesDirectory, "Pictures"), name: name, defaults: .standard)

    /// Son kullanılan ad ayarlarda durur; ad değiştiyse eski klasör yenisine taşınır.
    static func picturesFolder(in root: URL, name: String, defaults: UserDefaults) -> URL {
        let folder = root.appendingPathComponent(name)
        if let last = defaults.string(forKey: "folderName"), last != name { move(root.appendingPathComponent(last), into: folder) }
        defaults.set(name, forKey: "folderName")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Geçmiş dizini ve küçük resimler; ada değil kimliğe bağlı
    static let support: URL = {
        let root = Self.root(.applicationSupportDirectory, "Support")
        let folder = root.appendingPathComponent(id)
        if testRoot == nil { move(root.appendingPathComponent("Kare"), into: folder) } // 0.1 sürümünün yeri
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    private static func root(_ dir: FileManager.SearchPathDirectory, _ testName: String) -> URL {
        testRoot?.appendingPathComponent(testName) ?? FileManager.default.urls(for: dir, in: .userDomainMask)[0]
    }

    /// Klasörü taşır; hedef zaten varsa içindekileri tek tek aktarır, aynı adlı dosyanın üstüne yazmaz.
    static func move(_ old: URL, into new: URL) {
        let fm = FileManager.default
        guard old.standardizedFileURL != new.standardizedFileURL, fm.fileExists(atPath: old.path) else { return }
        if !fm.fileExists(atPath: new.path) {
            try? fm.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.moveItem(at: old, to: new)) != nil { return }
        }
        try? fm.createDirectory(at: new, withIntermediateDirectories: true)
        for file in (try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil)) ?? [] {
            let target = new.appendingPathComponent(file.lastPathComponent)
            if !fm.fileExists(atPath: target.path) { try? fm.moveItem(at: file, to: target) }
        }
        if (try? fm.contentsOfDirectory(atPath: old.path))?.isEmpty == true { try? fm.removeItem(at: old) }
    }
}
