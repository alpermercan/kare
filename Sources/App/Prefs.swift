import AppKit
import Carbon.HIToolbox

/// Arayüz metni: Türkçe ve İngilizce yan yana durur, dil seçimi tek yerden.
func L(_ tr: String, _ en: String) -> String { Prefs.shared.isTurkish ? tr : en }

enum HotKeyAction: String, CaseIterable, Identifiable {
    case quick, draw, screen, history, text
    var id: String { rawValue }

    var title: String {
        switch self {
        case .quick: return L("Seç ve kopyala", "Select and copy")
        case .draw: return L("Seç, çiz, kopyala", "Select, draw, copy")
        case .screen: return L("Bütün ekranı kopyala", "Copy whole screen")
        case .history: return L("Geçmiş", "History")
        case .text: return L("Ekrandan yazı seç", "Select text on screen")
        }
    }

    var symbol: String {
        switch self {
        case .quick: return "viewfinder"
        case .draw: return "pencil.tip.crop.circle"
        case .screen: return "menubar.dock.rectangle"
        case .history: return "square.stack"
        case .text: return "text.viewfinder"
        }
    }

    var fallback: KeyCombo {
        // Hepsi sol elle: ⇧⌘ + sayı. 3 ve 4 macOS'taki anlamıyla kalır,
        // ⇧⌘5 ekran kaydı için macOS'a bırakılır.
        let key: Int
        switch self {
        case .history: key = kVK_ANSI_1
        case .draw: key = kVK_ANSI_2
        case .screen: key = kVK_ANSI_3
        case .quick: key = kVK_ANSI_4
        case .text: key = kVK_ANSI_6
        }
        return KeyCombo(code: UInt32(key), mods: UInt32(shiftKey | cmdKey))
    }
}

final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let d = UserDefaults.standard

    enum Language: String, CaseIterable { case auto, tr, en }

    @Published var language: Language { didSet { d.set(language.rawValue, forKey: "language") } }
    @Published var keepTexts: Bool { didSet { d.set(keepTexts, forKey: "keepTexts") } }
    @Published var keepImages: Bool { didSet { d.set(keepImages, forKey: "keepImages") } }
    @Published var paused: Bool { didSet { d.set(paused, forKey: "paused") } }
    @Published var retentionDays: Int { didSet { d.set(retentionDays, forKey: "retentionDays") } }
    @Published var sound: Bool { didSet { d.set(sound, forKey: "sound") } }
    @Published var checkUpdates: Bool { didSet { d.set(checkUpdates, forKey: "checkUpdates") } }
    @Published var showToast: Bool { didSet { d.set(showToast, forKey: "showToast") } }
    @Published private(set) var hotKeys: [HotKeyAction: KeyCombo] = [:]

    var welcomed: Bool {
        get { d.bool(forKey: "welcomed") }
        set { d.set(newValue, forKey: "welcomed") }
    }

    private init() {
        d.register(defaults: ["keepTexts": true, "keepImages": true, "retentionDays": 90, "showToast": true, "checkUpdates": true])
        language = Language(rawValue: d.string(forKey: "language") ?? "") ?? .auto
        keepTexts = d.bool(forKey: "keepTexts")
        keepImages = d.bool(forKey: "keepImages")
        paused = d.bool(forKey: "paused")
        retentionDays = d.integer(forKey: "retentionDays")
        sound = d.bool(forKey: "sound")
        showToast = d.bool(forKey: "showToast")
        checkUpdates = d.bool(forKey: "checkUpdates")
        for a in HotKeyAction.allCases {
            if let s = d.string(forKey: "hotkey.\(a.rawValue)") {
                hotKeys[a] = KeyCombo(stored: s) // boş metin: kapalı
            } else {
                hotKeys[a] = a.fallback
            }
        }
    }

    func setHotKey(_ combo: KeyCombo?, for action: HotKeyAction) {
        // Birleşim başka bir işteyse ikisi yer değiştirir.
        if let combo, let other = hotKeys.first(where: { $0.key != action && $0.value == combo })?.key {
            write(hotKeys[action], for: other)
        }
        write(combo, for: action)
    }

    private func write(_ combo: KeyCombo?, for action: HotKeyAction) {
        hotKeys[action] = combo
        d.set(combo?.stored ?? "", forKey: "hotkey.\(action.rawValue)")
    }

    func resetHotKeys() {
        for a in HotKeyAction.allCases {
            hotKeys[a] = a.fallback
            d.removeObject(forKey: "hotkey.\(a.rawValue)")
        }
    }

    var hotKeysAreDefault: Bool { HotKeyAction.allCases.allSatisfy { hotKeys[$0] == $0.fallback } }

    var isTurkish: Bool {
        switch language {
        case .tr: return true
        case .en: return false
        case .auto: return Locale.preferredLanguages.contains { $0.hasPrefix("tr") }
        }
    }

    var locale: Locale { Locale(identifier: isTurkish ? "tr_TR" : "en_US") }
}

struct KeyCombo: Equatable, Hashable {
    var code: UInt32
    var mods: UInt32

    init(code: UInt32, mods: UInt32) { self.code = code; self.mods = mods }

    init?(stored: String) {
        let p = stored.split(separator: ":").compactMap { UInt32($0) }
        guard p.count == 2 else { return nil }
        self.init(code: p[0], mods: p[1])
    }

    init?(event: NSEvent) {
        var m = 0
        let f = event.modifierFlags
        if f.contains(.command) { m |= cmdKey }
        if f.contains(.option) { m |= optionKey }
        if f.contains(.control) { m |= controlKey }
        if f.contains(.shift) { m |= shiftKey }
        let isF = Self.functionKeys[Int(event.keyCode)] != nil
        // Tek başına harf ya da yalnız ⇧ yazmayı bozar; F tuşları serbest.
        guard isF || m & (cmdKey | optionKey | controlKey) != 0 else { return nil }
        self.init(code: UInt32(event.keyCode), mods: UInt32(m))
    }

    var stored: String { "\(code):\(mods)" }

    var keys: [String] {
        var k: [String] = []
        let m = Int(mods)
        if m & controlKey != 0 { k.append("⌃") }
        if m & optionKey != 0 { k.append("⌥") }
        if m & shiftKey != 0 { k.append("⇧") }
        if m & cmdKey != 0 { k.append("⌘") }
        k.append(Self.name(of: Int(code)))
        return k
    }

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
        kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
    ]

    static func name(of code: Int) -> String {
        if let f = functionKeys[code] { return f }
        switch code {
        case kVK_Space: return L("Boşluk", "Space")
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default: break
        }
        // Tuşun, kullanıcının klavye düzenindeki karşılığı
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var len = 0
        var chars = [UniChar](repeating: 0, count: 4)
        data.withUnsafeBytes { raw in
            _ = UCKeyTranslate(raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(code),
                               UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                               OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
        }
        let s = String(utf16CodeUnits: chars, count: len)
        return s.isEmpty ? "?" : s.uppercased(with: Prefs.shared.locale)
    }
}
