import AppKit
import Security

struct Version: Comparable, CustomStringConvertible {
    let parts: [Int]
    init?(_ s: String) {
        let clean = s.hasPrefix("v") ? String(s.dropFirst()) : s
        let p = clean.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !p.isEmpty, p.allSatisfy({ $0 != nil }) else { return nil }
        parts = p.compactMap { $0 }
    }
    var description: String { parts.map(String.init).joined(separator: ".") }
    private func at(_ i: Int) -> Int { i < parts.count ? parts[i] : 0 }
    static func < (a: Version, b: Version) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) where a.at(i) != b.at(i) { return a.at(i) < b.at(i) }
        return false
    }
    static func == (a: Version, b: Version) -> Bool { !(a < b) && !(b < a) }
}

/// GitHub'daki son sürüme bakar, istenirse indirip kendini değiştirir.
/// İndirilen paket aynı ekibin imzasını taşımıyorsa kurulmaz.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    enum State: Equatable { case idle, checking, current, available(String), installing, failed(String) }
    @Published private(set) var state = State.idle

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        let tag_name: String
        let assets: [Asset]
    }

    enum Problem: LocalizedError {
        case network, noPackage, badSignature, notNewer, readOnly
        var errorDescription: String? {
            switch self {
            case .network: return L("GitHub'a ulaşılamadı", "Could not reach GitHub")
            case .noPackage: return L("Sürümde kurulacak paket yok", "The release has no package")
            case .badSignature: return L("Paketin imzası doğrulanamadı, kurulmadı", "Signature check failed, nothing was installed")
            case .notNewer: return L("Paket daha yeni değil, kurulmadı", "The package is not newer, nothing was installed")
            case .readOnly: return L("Uygulamayı Uygulamalar klasörüne taşıyıp yeniden dene", "Move the app to Applications and try again")
            }
        }
    }

    private static func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }

    let version: Version
    private let feed: URL?
    private let app: URL
    private let team: String
    private var package: URL?
    private var timer: Timer?

    private convenience init() {
        let repo = Self.info("AppRepository")
        self.init(feed: repo.isEmpty ? nil : URL(string: "https://api.github.com/repos/\(repo)/releases/latest"),
                  version: Self.info("CFBundleShortVersionString"), app: Bundle.main.bundleURL, team: Self.info("AppTeam"))
    }

    init(feed: URL?, version: String, app: URL, team: String) {
        self.feed = feed
        self.version = Version(version) ?? Version("0")!
        self.app = app
        self.team = team
    }

    /// Günde en çok bir kez, kendiliğinden
    func start() {
        guard feed != nil else { return }
        let run: () -> Void = { [weak self] in
            let last = UserDefaults.standard.double(forKey: "lastUpdateCheck")
            guard let self, Prefs.shared.checkUpdates, Date().timeIntervalSince1970 - last > 86400 else { return }
            Task { await self.check() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in MainActor.assumeIsolated(run) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { MainActor.assumeIsolated(run) }
    }

    func check() async {
        guard let feed, state != .checking, state != .installing else { return }
        state = .checking
        do {
            var request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastUpdateCheck")
            let code = (response as? HTTPURLResponse)?.statusCode ?? 200
            if code == 404 { state = .current; return } // henüz yayımlanmış sürüm yok
            guard code == 200 else { throw Problem.network }
            let release = try JSONDecoder().decode(Release.self, from: data)
            guard let new = Version(release.tag_name), new > version else { state = .current; return }
            guard let zip = release.assets.first(where: { $0.name.hasSuffix(".zip") }) else { throw Problem.noPackage }
            package = zip.browser_download_url
            state = .available(new.description)
        } catch {
            state = .failed((error as? Problem ?? .network).localizedDescription)
        }
    }

    /// Kurulan uygulamanın yeni yerini döndürür.
    @discardableResult
    func install(relaunch: Bool = true) async -> URL? {
        guard let package, state != .installing else { return nil }
        state = .installing
        do {
            let (file, response) = try await URLSession.shared.download(from: package)
            guard ((response as? HTTPURLResponse)?.statusCode ?? 200) == 200 else { throw Problem.network }
            let (app, team, version) = (app, team, version)
            let new = try await Task.detached { try Self.replace(app, with: file, team: team, newerThan: version) }.value
            if relaunch { Self.relaunch(new) }
            state = .idle
            return new
        } catch {
            state = .failed((error as? Problem ?? .network).localizedDescription)
            return nil
        }
    }

    private nonisolated static func replace(_ app: URL, with zip: URL, team: String, newerThan version: Version) throws -> URL {
        let fm = FileManager.default
        guard fm.isWritableFile(atPath: app.deletingLastPathComponent().path), !app.path.contains("/AppTranslocation/"),
              let work = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true) else { throw Problem.readOnly }
        defer { try? fm.removeItem(at: work) }
        let unpacked = work.appendingPathComponent("yeni")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.path, unpacked.path]
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0,
              let new = try? fm.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" })
        else { throw Problem.noPackage }
        try verify(new, team: team, newerThan: version)

        // Ad değişmiş olabilir: yeni adıyla aynı klasöre konur. Olmazsa eskisi geri gelir.
        let target = app.deletingLastPathComponent().appendingPathComponent(new.lastPathComponent)
        let backup = work.appendingPathComponent("eski.app")
        try fm.moveItem(at: app, to: backup)
        do { try fm.moveItem(at: new, to: target) } catch {
            try? fm.moveItem(at: backup, to: app)
            throw Problem.readOnly
        }
        return target
    }

    nonisolated static func verify(_ app: URL, team: String, newerThan version: Version) throws {
        var code: SecStaticCode?, rule: SecRequirement?
        let text = "anchor apple generic and identifier \"\(AppInfo.id)\" and certificate leaf[subject.OU] = \"\(team)\""
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard !team.isEmpty, SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &rule) == errSecSuccess, let rule,
              SecStaticCodeCheckValidity(code, flags, rule) == errSecSuccess else { throw Problem.badSignature }
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard let v = (info?["CFBundleShortVersionString"] as? String).flatMap(Version.init), v > version else { throw Problem.notNewer }
    }

    private static func relaunch(_ app: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; open \"$2\"", "sh", "\(getpid())", app.path]
        try? p.run()
        NSApp.terminate(nil)
    }
}
