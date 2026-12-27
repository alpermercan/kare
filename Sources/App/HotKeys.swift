import Carbon.HIToolbox
import AppKit

/// Sistem genelindeki kısayollar. Erişilebilirlik izni gerektirmez.
@MainActor
final class HotKeys: ObservableObject {
    static let shared = HotKeys()
    var onPress: (HotKeyAction) -> Void = { _ in }
    /// macOS'un vermediği kısayollar (başka bir uygulama tutuyor)
    @Published private(set) var failed: Set<HotKeyAction> = []

    private var refs: [EventHotKeyRef] = []
    private var installed = false

    func reload() {
        guard HistoryStore.testRoot == nil else { return } // sınamalar sistem kısayollarına dokunmasın
        installHandler()
        unregister()
        SystemKeys.take(Array(Prefs.shared.hotKeys.values))
        failed = []
        for (i, action) in HotKeyAction.allCases.enumerated() {
            guard let combo = Prefs.shared.hotKeys[action] else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x4B415245 /* KARE */, id: UInt32(i))
            let status = RegisterEventHotKey(combo.code, combo.mods, id, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) } else { failed.insert(action) }
        }
    }

    /// Ayarlarda yeni kısayol kaydedilirken eskileri devreye girmesin.
    func suspend() {
        guard HistoryStore.testRoot == nil else { return }
        unregister()
        SystemKeys.silenceAll()
    }

    private func unregister() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
    }

    private func installHandler() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let index = Int(id.id)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard HotKeyAction.allCases.indices.contains(index) else { return }
                    HotKeys.shared.onPress(HotKeyAction.allCases[index])
                }
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
