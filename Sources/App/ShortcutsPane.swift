import SwiftUI
import AppKit
import Carbon.HIToolbox

/// Kısayollar klavyenin üstünde durur: satıra gelince tuşlar yanar, tıklayınca yeni birleşim basılır.
@MainActor
final class ShortcutRecorder: ObservableObject {
    @Published var hovered: HotKeyAction?
    @Published private(set) var recording: HotKeyAction?
    /// Kayıt sırasında o an basılı tuşlar
    @Published private(set) var held: Set<Int> = []
    @Published private(set) var refused = 0
    private var monitor: Any?
    private var ending = false

    var lit: Set<Int> {
        if recording != nil { return held }
        guard let hovered, let combo = Prefs.shared.hotKeys[hovered] else { return [] }
        return Self.keys(combo)
    }

    static func keys(_ c: KeyCombo) -> Set<Int> {
        var k: Set<Int> = [Int(c.code)]
        let m = Int(c.mods)
        if m & cmdKey != 0 { k.insert(kVK_Command) }
        if m & shiftKey != 0 { k.insert(kVK_Shift) }
        if m & optionKey != 0 { k.insert(kVK_Option) }
        if m & controlKey != 0 { k.insert(kVK_Control) }
        return k
    }

    func start(_ action: HotKeyAction) {
        if recording == action { return stop() }
        if monitor == nil {
            HotKeys.shared.suspend()
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] e in
                guard let self else { return e }
                handle(e)
                return nil
            }
        }
        ending = false
        held = []
        recording = action
    }

    func stop() {
        guard recording != nil || monitor != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        held = []
        HotKeys.shared.reload()
    }

    private func handle(_ e: NSEvent) {
        guard let action = recording, !ending else { return }
        var mods: Set<Int> = []
        if e.modifierFlags.contains(.command) { mods.insert(kVK_Command) }
        if e.modifierFlags.contains(.shift) { mods.insert(kVK_Shift) }
        if e.modifierFlags.contains(.option) { mods.insert(kVK_Option) }
        if e.modifierFlags.contains(.control) { mods.insert(kVK_Control) }
        guard e.type == .keyDown else { held = mods; return }

        let plain = mods.isEmpty
        if plain, e.keyCode == 53 { return stop() }
        if plain, e.keyCode == 51 { Prefs.shared.setHotKey(nil, for: action); return stop() }
        held = mods.union([Int(e.keyCode)])
        guard let combo = KeyCombo(event: e) else { refused += 1; return }
        Prefs.shared.setHotKey(combo, for: action)
        ending = true // basılan birleşim klavyede bir an yanık kalsın
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.stop() }
    }

    #if DEBUG
    func preview(_ keys: Set<Int>, for action: HotKeyAction) { recording = action; held = keys }
    #endif
}

struct ShortcutsPane: View {
    @StateObject private var recorder = ShortcutRecorder()
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var hotKeys = HotKeys.shared

    static let order: [HotKeyAction] = [.quick, .draw, .screen, .history, .text]

    var body: some View {
        VStack(spacing: 22) {
            KeyboardView(lit: recorder.lit, assigned: assigned)
            VStack(spacing: 4) {
                ForEach(Self.order) { ShortcutRow(action: $0, recorder: recorder, note: note($0)) }
            }
            HStack {
                Spacer()
                Button(L("Varsayılana dön", "Reset to defaults")) {
                    recorder.stop()
                    prefs.resetHotKeys()
                    hotKeys.reload()
                }
                .disabled(prefs.hotKeysAreDefault)
                .opacity(prefs.hotKeysAreDefault ? 0 : 1)
            }
        }
        .padding(.horizontal, 30)
        .padding(.top, 6)
        .onDisappear { recorder.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in recorder.stop() }
        #if DEBUG
        .onAppear { DebugRender.recorder = recorder }
        #endif
    }

    private var assigned: [Int: HotKeyAction] {
        var r: [Int: HotKeyAction] = [:]
        for a in Self.order.reversed() { if let c = prefs.hotKeys[a] { r[Int(c.code)] = a } }
        return r
    }

    private func note(_ a: HotKeyAction) -> String? {
        guard let c = prefs.hotKeys[a] else { return nil }
        if hotKeys.failed.contains(a) { return L("Başka bir uygulama kullanıyor", "Used by another app") }
        guard let who = SystemKeys.replaced(c) else { return nil }
        return SystemKeys.available ? L("\(who) yerine", "Replaces \(who)") : L("\(who) kullanıyor", "Used by \(who)")
    }
}

private struct ShortcutRow: View {
    let action: HotKeyAction
    @ObservedObject var recorder: ShortcutRecorder
    let note: String?
    @ObservedObject private var prefs = Prefs.shared

    private var recording: Bool { recorder.recording == action }
    private var active: Bool { recording || (recorder.recording == nil && recorder.hovered == action) }
    private let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    var body: some View {
        Button { recorder.start(action) } label: {
            HStack(spacing: 13) {
                Image(systemName: action.symbol)
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 24)
                Text(action.title).font(.system(size: 14, weight: .medium))
                if let note { Text(note).font(.system(size: 12)).foregroundStyle(.secondary) }
                Spacer()
                caps
            }
            .padding(.leading, 14).padding(.trailing, 10)
            .frame(height: 48)
            .background(.primary.opacity(active ? 0.09 : 0.04), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(recording ? 0.75 : 0), lineWidth: 1.5))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { recorder.hovered = action } else if recorder.hovered == action { recorder.hovered = nil }
        }
        .modifier(Shake(count: recording ? CGFloat(recorder.refused) : 0))
        .animation(.easeOut(duration: 0.3), value: recorder.refused)
        .accessibilityLabel(action.title)
        .accessibilityValue(prefs.hotKeys[action]?.keys.joined(separator: " ") ?? L("Yok", "None"))
        .accessibilityHint(L("Değiştirmek için bas", "Press to change"))
    }

    @ViewBuilder private var caps: some View {
        if recording, recorder.held.isEmpty {
            Text(L("Yeni kısayola bas", "Press new shortcut")).font(.system(size: 13)).foregroundStyle(.secondary).padding(.trailing, 6)
        } else if recording {
            KeyCaps(keys: symbols(recorder.held))
        } else if let c = prefs.hotKeys[action] {
            KeyCaps(combo: c)
        } else {
            Text(L("Yok", "None")).font(.system(size: 13)).foregroundStyle(.tertiary).padding(.trailing, 6)
        }
    }

    private func symbols(_ held: Set<Int>) -> [String] {
        let mods = [(kVK_Control, "⌃"), (kVK_Option, "⌥"), (kVK_Shift, "⇧"), (kVK_Command, "⌘")]
        let key = held.subtracting(mods.map(\.0)).first
        return mods.filter { held.contains($0.0) }.map(\.1) + (key.map { [KeyCombo.name(of: $0)] } ?? [])
    }
}

private struct Shake: GeometryEffect {
    var count: CGFloat
    var animatableData: CGFloat { get { count } set { count = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 6 * sin(count * .pi * 4), y: 0))
    }
}

/// Kullanıcının klavye düzeniyle çizilen Mac klavyesi
struct KeyboardView: View {
    let lit: Set<Int>
    let assigned: [Int: HotKeyAction]
    @Environment(\.colorScheme) private var scheme
    private let gap: CGFloat = 5
    private let unit: CGFloat = 640 / 14.5

    private struct Key: Identifiable { let id: Int; let width: CGFloat }

    private var rows: [[Key]] {
        let iso = KBGetLayoutType(Int16(LMGetKbdType())) == UInt32(kKeyboardISO)
        func k(_ codes: [Int]) -> [Key] { codes.map { Key(id: $0, width: 1) } }
        return [
            k([iso ? 10 : 50, 18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24]) + [Key(id: 51, width: 1.5)],
            [Key(id: 48, width: 1.5)] + k([12, 13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30, 42]),
            [Key(id: 57, width: 1.75)] + k([0, 1, 2, 3, 5, 4, 38, 40, 37, 41, 39]) + [Key(id: 36, width: 1.75)],
            (iso ? [Key(id: 56, width: 1.25), Key(id: 50, width: 1)] : [Key(id: 56, width: 2.25)])
                + k([6, 7, 8, 9, 11, 45, 46, 43, 47, 44]) + [Key(id: 60, width: 2.25)],
            k([63, 59, 58]) + [Key(id: 55, width: 1.25), Key(id: 49, width: 5), Key(id: 54, width: 1.25)] + k([61, 123, 126, 124]),
        ]
    }

    var body: some View {
        VStack(spacing: gap) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: gap) {
                    ForEach(row) { key in
                        if key.id == 126 { // yukarı ve aşağı ok tek tuş yerini paylaşır
                            VStack(spacing: 2) { cap(key, height: 18); cap(Key(id: 125, width: 1), height: 18) }
                        } else {
                            cap(key)
                        }
                    }
                }
            }
        }
        .animation(.easeOut(duration: 0.12), value: lit)
        .accessibilityHidden(true)
    }

    private func cap(_ key: Key, height: CGFloat = 38) -> some View {
        let on = lit.contains(key.id)
        let action = assigned[key.id]
        let shape = RoundedRectangle(cornerRadius: height < 30 ? 5 : 8, style: .continuous)
        return ZStack {
            shape.fill(Color.primary.opacity(on ? 1 : action != nil ? 0.2 : 0.055))
            if !on { shape.strokeBorder(Color.primary.opacity(action != nil ? 0.22 : 0.06), lineWidth: 1) }
            if let action {
                VStack(spacing: 2) {
                    Image(systemName: action.symbol).font(.system(size: 13, weight: .semibold)).frame(height: 15)
                    Text(label(key.id)).font(.system(size: 9.5, weight: .semibold))
                }
            } else {
                Text(label(key.id)).font(.system(size: height < 30 ? 9 : 12, weight: .medium)).opacity(on ? 1 : 0.42)
            }
        }
        .foregroundStyle(on ? AnyShapeStyle(scheme == .dark ? Color.black : .white) : AnyShapeStyle(Color.primary))
        .frame(width: key.width * unit - gap, height: height)
        .scaleEffect(on ? 0.96 : 1)
    }

    private func label(_ code: Int) -> String {
        switch code {
        case 63: return "fn"
        case 59: return "⌃"
        case 58, 61: return "⌥"
        case 55, 54: return "⌘"
        case 56, 60: return "⇧"
        case 57: return "⇪"
        case 49: return ""
        default: return KeyCombo.name(of: code)
        }
    }
}
