import AppKit
import ScreenCaptureKit

/// Kısayola basıldığı andaki ekran: seçim bu donmuş görüntünün üstünde yapılır,
/// böylece açık menüler ve ipuçları da yakalanabilir.
struct FrozenScreen {
    let screen: NSScreen
    let image: CGImage
    /// Ekrandaki pencereler, önden arkaya; sol üst köşeye göre
    let windows: [Window]
    struct Window { let frame: CGRect; let app: String?; let bundle: String? }
}

@MainActor
enum ScreenGrabber {
    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    static func freeze(only: NSScreen? = nil) async throws -> [FrozenScreen] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let me = content.applications.filter { $0.processID == getpid() }
        var result: [FrozenScreen] = []
        for screen in only.map({ [$0] }) ?? NSScreen.screens {
            guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else { continue }
            let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
            let config = SCStreamConfiguration()
            config.width = Int(screen.frame.width * screen.backingScaleFactor)
            config.height = Int(screen.frame.height * screen.backingScaleFactor)
            config.showsCursor = false
            config.captureResolution = .best
            config.colorSpaceName = CGColorSpace.sRGB
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            result.append(FrozenScreen(screen: screen, image: image, windows: windows(on: screen)))
        }
        return result
    }

    private static func windows(on screen: NSScreen) -> [FrozenScreen.Window] {
        let bounds = CGDisplayBounds(screen.displayID)
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return info.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: dict),
                  rect.width > 60, rect.height > 40, rect.intersects(bounds) else { return nil }
            let local = rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
                .intersection(CGRect(origin: .zero, size: bounds.size))
            return .init(frame: local, app: w[kCGWindowOwnerName as String] as? String,
                         bundle: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier)
        }
    }
}

extension NSWindow {
    /// Sınamalarda pencere kullanıcının işini bölmesin: görünmez, odak almaz.
    func orderQuietly() {
        if ProcessInfo.processInfo.arguments.contains("--render") {
            level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1) // bütün pencerelerin arkası
        } else {
            alphaValue = 0
            ignoresMouseEvents = true
        }
        orderFrontRegardless()
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    static var underMouse: NSScreen {
        screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? main ?? screens[0]
    }
}
