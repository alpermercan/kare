import SwiftUI
import AppKit

// MARK: İlk açılış

@MainActor
enum WelcomeWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: WelcomeView { window?.close() }))
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        guard HistoryStore.testRoot == nil else { window?.orderQuietly(); return }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    #if DEBUG
    static var current: NSWindow? { window }
    #endif
}

struct WelcomeView: View {
    let done: () -> Void
    @ObservedObject private var prefs = Prefs.shared
    @State private var allowed = ScreenGrabber.hasPermission

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            Text(AppInfo.name).font(.system(size: 28, weight: .bold)).padding(.top, 10)
            VStack(spacing: 14) {
                ForEach([HotKeyAction.quick, .draw, .screen, .history]) { a in
                    HStack {
                        Text(a.title).font(.system(size: 14))
                        Spacer()
                        if let c = prefs.hotKeys[a] { KeyCaps(combo: c) }
                    }
                }
            }
            .padding(.top, 28)
            Button {
                if allowed { done() } else {
                    CGRequestScreenCaptureAccess()
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                }
            } label: {
                Text(allowed ? L("Başla", "Start") : L("Ekran kaydına izin ver", "Allow screen recording"))
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity).frame(height: 40)
                    .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                    .background(.primary, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .keyboardShortcut(.defaultAction)
            .padding(.top, 32)
        }
        .padding(.horizontal, 36).padding(.top, 44).padding(.bottom, 32)
        .frame(width: 400)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in allowed = ScreenGrabber.hasPermission }
    }
}
