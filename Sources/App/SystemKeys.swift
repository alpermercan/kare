import AppKit
import Carbon.HIToolbox

/// macOS'un kendi kısayollarını (⇧⌘4, ⌘Boşluk…) Kare açıkken devralır, kapanırken geri verir.
/// Sistem ayar dosyasına yazmaz; durum yalnız o oturumdaki pencere sunucusundadır.
/// Kullanılan işlevler belgelenmemiştir; bulunamazlarsa çakışma ayarlarda gösterilir.
@MainActor
enum SystemKeys {
    private typealias GetValue = @convention(c) (Int32, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias IsEnabled = @convention(c) (Int32) -> Bool
    private typealias SetEnabled = @convention(c) (Int32, Bool) -> Int32

    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
    }
    private static let getValue = symbol("CGSGetSymbolicHotKeyValue", GetValue.self)
    private static let isEnabled = symbol("CGSIsSymbolicHotKeyEnabled", IsEnabled.self)
    private static let setEnabled = symbol("CGSSetSymbolicHotKeyEnabled", SetEnabled.self)
    static var available: Bool { getValue != nil && isEnabled != nil && setEnabled != nil }

    /// Kapattıklarımız. Diskte de durur: Kare çökerse sonraki açılışta geri verilebilsin.
    private static var taken: Set<Int32> {
        get { Set((UserDefaults.standard.array(forKey: "takenSystemKeys") as? [Int] ?? []).map(Int32.init)) }
        set { UserDefaults.standard.set(newValue.map(Int.init).sorted(), forKey: "takenSystemKeys") }
    }

    /// Yalnız bu birleşimleri kullanan sistem kısayolları kapalı kalır, gerisi geri açılır.
    static func take(_ combos: [KeyCombo]) {
        apply(Set(combos.flatMap(ids)))
    }

    /// Ayarlarda tuş kaydedilirken ⇧⌘4 ekran görüntüsü çekmesin diye hepsi susar.
    static func silenceAll() {
        apply(Set((0..<400).filter { value($0) != nil }))
    }

    static func releaseAll() { apply([]) }

    private static func apply(_ wanted: Set<Int32>) {
        guard available, let isEnabled, let setEnabled else { return }
        var now = taken
        for id in now.subtracting(wanted) { _ = setEnabled(id, true); now.remove(id) }
        for id in wanted.subtracting(now) where isEnabled(id) { now.insert(id) }
        taken = now // önce kaydet, sonra kapat
        for id in now { _ = setEnabled(id, false) }
    }

    /// Birleşimin macOS'taki sahibi; ekran görüntüsü kısayolları zaten yerini aldıklarımız
    static func replaced(_ combo: KeyCombo) -> String? {
        let found = ids(combo).filter { taken.contains($0) || isEnabled?($0) == true }
        if found.contains(64) { return "Spotlight" }
        return found.contains { !(28...31).contains($0) && !(181...185).contains($0) } ? "macOS" : nil
    }

    private static func ids(_ combo: KeyCombo) -> [Int32] {
        (0..<400).filter { value($0) == combo }
    }

    private static func value(_ id: Int32) -> KeyCombo? {
        var char: UInt16 = 0, code: UInt16 = 0, flags: UInt64 = 0
        guard let getValue, getValue(id, &char, &code, &flags) == 0, code != 0xFFFF, flags != 0 else { return nil }
        var m = 0
        if flags & CGEventFlags.maskCommand.rawValue != 0 { m |= cmdKey }
        if flags & CGEventFlags.maskShift.rawValue != 0 { m |= shiftKey }
        if flags & CGEventFlags.maskAlternate.rawValue != 0 { m |= optionKey }
        if flags & CGEventFlags.maskControl.rawValue != 0 { m |= controlKey }
        return KeyCombo(code: UInt32(code), mods: UInt32(m))
    }
}
