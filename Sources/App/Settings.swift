import SwiftUI
import AppKit
import ServiceManagement

@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func show(_ tab: SettingsTab = .shortcuts) {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.backgroundColor = NSColor(name: nil) { a in // duvar kâğıdı rengi karışmasın
                NSColor(white: a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.085 : 0.965, alpha: 1)
            }
            w.center()
            window = w
        }
        SettingsNav.shared.tab = tab
        window?.title = L("Ayarlar", "Settings")
        guard HistoryStore.testRoot == nil else { window?.orderQuietly(); return }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    #if DEBUG
    static var current: NSWindow? { window }
    #endif
}

enum SettingsTab: CaseIterable {
    case shortcuts, history, general
    var title: String {
        switch self {
        case .shortcuts: return L("Kısayollar", "Shortcuts")
        case .history: return L("Geçmiş", "History")
        case .general: return L("Genel", "General")
        }
    }
}

@MainActor
final class SettingsNav: ObservableObject {
    static let shared = SettingsNav()
    @Published var tab = SettingsTab.shortcuts
}

struct SettingsView: View {
    @ObservedObject private var nav = SettingsNav.shared
    @ObservedObject private var prefs = Prefs.shared // dil değişince yeniden çizilsin

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(SettingsTab.allCases, id: \.self) { t in
                    Button { nav.tab = t } label: {
                        Text(t.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(nav.tab == t ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                            .padding(.horizontal, 14).frame(height: 28)
                            .background(.primary.opacity(nav.tab == t ? 0.12 : 0), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(height: 52)
            switch nav.tab {
            case .shortcuts: ShortcutsPane()
            case .history: HistoryPane()
            case .general: GeneralPane()
            }
            Spacer(minLength: 0)
        }
        .frame(width: 700, height: 594)
        .ignoresSafeArea()
    }
}

private struct HistoryPane: View {
    @ObservedObject private var prefs = Prefs.shared
    @State private var desktop: [URL] = []
    @State private var importing: Int?
    @State private var ask = false

    var body: some View {
        Form {
            Section {
                Toggle(L("Kopyalanan yazıları sakla", "Keep copied text"), isOn: $prefs.keepTexts)
                Toggle(L("Kopyalanan görüntüleri sakla", "Keep copied images"), isOn: $prefs.keepImages)
                Picker(L("Saklama süresi", "Keep for"), selection: $prefs.retentionDays) {
                    Text(L("30 gün", "30 days")).tag(30)
                    Text(L("90 gün", "90 days")).tag(90)
                    Text(L("1 yıl", "1 year")).tag(365)
                    Text(L("Süresiz", "Forever")).tag(0)
                }
            }
            Section {
                LabeledContent(L("Görüntü klasörü", "Image folder")) {
                    Button(L("Aç", "Open")) { NSWorkspace.shared.open(HistoryStore.imageFolder) }
                }
                if let importing {
                    ProgressView(value: Double(importing), total: Double(max(desktop.count, 1)))
                } else if !desktop.isEmpty {
                    LabeledContent(L("Masaüstünde \(desktop.count) ekran görüntüsü", "\(desktop.count) screenshots on the Desktop")) {
                        Button(L("Geçmişe taşı…", "Move to history…")) { ask = true }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .task {
            guard HistoryStore.testRoot == nil else { return }
            desktop = await Task.detached { HistoryStore.desktopScreenshots() }.value
        }
        .confirmationDialog(L("\(desktop.count) ekran görüntüsü masaüstünden kaldırılıp geçmişe taşınsın mı?",
                              "Move \(desktop.count) screenshots from the Desktop to history?"), isPresented: $ask) {
            Button(L("Taşı", "Move")) {
                importing = 0
                Task {
                    _ = await HistoryStore.shared.importFiles(desktop) { importing = $0 }
                    importing = nil
                    desktop = await Task.detached { HistoryStore.desktopScreenshots() }.value
                }
            }
        } message: {
            Text(L("Dosyalar Resimler/\(AppInfo.name) klasörüne gider ve süresiz saklanır.", "Files go to Pictures/\(AppInfo.name) and are kept until you delete them."))
        }
    }
}

private struct GeneralPane: View {
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var updater = Updater.shared
    @State private var login = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section {
                Toggle(L("Mac açılınca başlat", "Open at login"), isOn: $login)
                    .onChange(of: login) { _, on in
                        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
                        catch { login = SMAppService.mainApp.status == .enabled }
                    }
                Toggle(L("Köşede önizleme", "Corner preview"), isOn: $prefs.showToast)
                Toggle(L("Deklanşör sesi", "Shutter sound"), isOn: $prefs.sound)
                Picker(L("Dil", "Language"), selection: $prefs.language) {
                    Text(L("Otomatik", "Automatic")).tag(Prefs.Language.auto)
                    Text("Türkçe").tag(Prefs.Language.tr)
                    Text("English").tag(Prefs.Language.en)
                }
            }
            Section {
                Toggle(L("Güncellemeleri kendiliğinden denetle", "Check for updates automatically"), isOn: $prefs.checkUpdates)
                LabeledContent(L("Sürüm \(updater.version)", "Version \(updater.version)")) { update }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder private var update: some View {
        switch updater.state {
        case .checking, .installing: ProgressView().controlSize(.small)
        case .available(let v): Button(L("\(v) sürümüne güncelle", "Update to \(v)")) { Task { await updater.install() } }
        case .current: Text(L("Güncel", "Up to date")).foregroundStyle(.secondary)
        case .idle: Button(L("Denetle", "Check")) { Task { await updater.check() } }
        case .failed(let why):
            Text(why).foregroundStyle(.red)
            Button(L("Yeniden dene", "Try again")) { Task { await updater.check() } }
        }
    }
}
