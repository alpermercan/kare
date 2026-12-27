import AppKit
import SwiftUI
import Combine

struct GridCell: Identifiable {
    let item: HistoryItem
    let x: CGFloat
    let width: CGFloat
    var id: String { item.id }
    var mid: CGFloat { x + width / 2 }
}

struct GridRow: Identifiable {
    let id: String
    var title: String?
    var cells: [GridCell] = []
    var height: CGFloat = 0
}

@MainActor
final class HistoryModel: ObservableObject {
    static let width: CGFloat = 884, inset: CGFloat = 18, gap: CGFloat = 10

    @Published var query = ""
    @Published var filter = HistoryStore.Filter.all
    @Published var selected: String?
    @Published var previewing = false
    /// ⌘ ya da ⇧ ile seçilenler
    @Published private(set) var picked: Set<String> = []
    /// Seri gönderim: panel başka uygulamaya geçince kapanmaz
    @Published var staysOpen = false
    /// Açık kalırken kopyalanan kartta kısa onay
    @Published private(set) var justCopied: String?
    @Published private(set) var rows: [GridRow] = []
    private(set) var results: [HistoryItem] = []
    private var bag = Set<AnyCancellable>()

    init() {
        Publishers.CombineLatest3($query.removeDuplicates(), $filter.removeDuplicates(), HistoryStore.shared.$items)
            .debounce(for: .milliseconds(30), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.rebuild() }
            .store(in: &bag)
        $query.dropFirst().removeDuplicates().sink { [weak self] _ in self?.selected = nil }.store(in: &bag)
        $filter.dropFirst().removeDuplicates().sink { [weak self] _ in self?.selected = nil }.store(in: &bag)
    }

    var current: HistoryItem? { results.first { $0.id == selected } }

    func reset() {
        query = ""
        filter = .all
        previewing = false
        picked = []
        justCopied = nil
        rebuild()
        selected = results.first?.id
    }

    func rebuild() {
        results = HistoryStore.shared.search(query, filter: filter)
        rows = Self.layout(results)
        if selected == nil || !results.contains(where: { $0.id == selected }) { selected = results.first?.id }
        if results.isEmpty { previewing = false }
        picked.formIntersection(HistoryStore.shared.items.map(\.id))
    }

    /// Satırları eşit yükseklikte, kenardan kenara dizer; günler arasında başlık açar.
    static func layout(_ items: [HistoryItem]) -> [GridRow] {
        let full = width - inset * 2, target: CGFloat = 132
        var rows: [GridRow] = []
        var line: [(HistoryItem, CGFloat)] = []
        var day = ""

        func flush(last: Bool) {
            guard !line.isEmpty else { return }
            let sum = line.reduce(0) { $0 + $1.1 }
            let space = full - gap * CGFloat(line.count - 1)
            let h = last ? min(target, space / sum) : min(space / sum, 178)
            var x: CGFloat = 0
            var row = GridRow(id: "r-" + line[0].0.id, height: h)
            for (item, a) in line {
                let w = a * h
                row.cells.append(GridCell(item: item, x: x, width: w))
                x += w + gap
            }
            rows.append(row)
            line = []
        }

        let cal = Calendar.current
        let f = DateFormatter()
        f.locale = Prefs.shared.locale
        let thisYear = cal.component(.year, from: Date())
        for item in items {
            let title: String
            if cal.isDateInToday(item.created) { title = L("Bugün", "Today") }
            else if cal.isDateInYesterday(item.created) { title = L("Dün", "Yesterday") }
            else {
                f.setLocalizedDateFormatFromTemplate(cal.component(.year, from: item.created) == thisYear ? "d MMMM EEEE" : "d MMMM yyyy")
                title = f.string(from: item.created)
            }
            if title != day {
                flush(last: true)
                day = title
                rows.append(GridRow(id: "h-" + title, title: title, height: 30))
            }
            line.append((item, item.kind == .text ? 1.45 : min(max(item.aspect, 0.62), 3.2)))
            let sum = line.reduce(0) { $0 + $1.1 }
            if sum * target + gap * CGFloat(line.count - 1) >= full { flush(last: false) }
        }
        flush(last: true)
        return rows
    }

    func step(_ d: Int) {
        guard let i = results.firstIndex(where: { $0.id == selected }) else { selected = results.first?.id; return }
        selected = results[min(max(i + d, 0), results.count - 1)].id
    }

    func stepRow(_ d: Int) {
        let lines = rows.filter { $0.title == nil }
        guard let r = lines.firstIndex(where: { $0.cells.contains { $0.id == selected } }),
              let cell = lines[r].cells.first(where: { $0.id == selected }), lines.indices.contains(r + d) else { return }
        selected = lines[r + d].cells.min { abs($0.mid - cell.mid) < abs($1.mid - cell.mid) }?.id
    }

    // MARK: İşler

    func copy(_ item: HistoryItem) {
        Clipboard.put(item)
        selected = item.id
        guard staysOpen else { return HistoryPanel.shared.hide() }
        justCopied = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            if self?.justCopied == item.id { self?.justCopied = nil }
        }
    }

    // MARK: Çoklu seçim

    var pickedItems: [HistoryItem] { HistoryStore.shared.items.filter { picked.contains($0.id) } }

    func toggle(_ item: HistoryItem) {
        if picked.remove(item.id) == nil { picked.insert(item.id) }
        selected = item.id
    }

    func extend(to item: HistoryItem) {
        guard let a = results.firstIndex(where: { $0.id == selected }), let b = results.firstIndex(where: { $0.id == item.id }) else { return }
        picked.formUnion(results[min(a, b)...max(a, b)].map(\.id))
        selected = item.id
    }

    func pickAll() { picked = Set(results.map(\.id)) }
    func clearPicked() { picked = [] }

    func dragItems(from item: HistoryItem) -> [HistoryItem] { picked.contains(item.id) ? pickedItems : [item] }

    func copyPicked() {
        guard !picked.isEmpty else { return }
        Clipboard.put(pickedItems)
        picked = []
        if !staysOpen { HistoryPanel.shared.hide() }
    }

    func deletePicked() {
        HistoryStore.shared.delete(picked)
        picked = []
    }

    func copyText(_ item: HistoryItem) {
        guard !item.text.isEmpty else { return NSSound.beep() }
        Clipboard.put(text: item.text)
        HistoryPanel.shared.hide()
        Toast.shared.show(text: item.text, success: true)
    }

    func copyPath(_ item: HistoryItem) {
        guard let url = item.url else { return NSSound.beep() }
        Clipboard.put(text: url.path)
        HistoryPanel.shared.hide()
    }

    func delete(_ item: HistoryItem) {
        let i = results.firstIndex { $0.id == item.id } ?? 0
        let next = results.indices.contains(i + 1) ? results[i + 1].id : (i > 0 ? results[i - 1].id : nil)
        if item.id == selected { selected = next }
        HistoryStore.shared.delete([item.id])
    }
}

@MainActor
final class HistoryPanel: NSPanel {
    static let shared = HistoryPanel()
    let model = HistoryModel()
    private var monitor: Any?

    private init() {
        let size = NSSize(width: HistoryModel.width, height: 600)
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        isMovableByWindowBackground = true

        let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.maskImage = Self.mask(24)
        let host = NSHostingView(rootView: HistoryView(model: model))
        host.frame = glass.bounds
        host.autoresizingMask = [.width, .height]
        glass.addSubview(host)
        contentView = glass
    }

    override var canBecomeKey: Bool { true }

    private static func mask(_ r: CGFloat) -> NSImage {
        let s = NSSize(width: r * 2 + 1, height: r * 2 + 1)
        let i = NSImage(size: s, flipped: false) {
            NSColor.black.setFill()
            NSBezierPath(roundedRect: $0, xRadius: r, yRadius: r).fill()
            return true
        }
        i.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        i.resizingMode = .stretch
        return i
    }

    func toggle() { isVisible ? hide() : show() }

    /// Sürüklerken panel solar ve fareyi geçirir; arkasında kalan pencereye de bırakılabilir.
    func dragBegan() {
        model.staysOpen = true
        ignoresMouseEvents = true
        animator().alphaValue = 0.25
    }

    func dragEnded(sent: Bool) {
        ignoresMouseEvents = false
        animator().alphaValue = 1
        if sent { model.clearPicked() }
        orderFrontRegardless()
    }

    func show() {
        guard !Capture.shared.isActive else { return }
        model.reset()
        let area = NSScreen.underMouse.visibleFrame
        setFrameOrigin(NSPoint(x: area.midX - frame.width / 2, y: area.midY - frame.height / 2 + area.height * 0.03))
        if HistoryStore.testRoot == nil { makeKeyAndOrderFront(nil) } else { orderQuietly() }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, isKeyWindow else { return e }
            return handle(e) ? nil : e
        }
    }

    /// Yeni ekran görüntüsü alınırken çekilir; seri gönderimde yerinde kalır (görüntüye zaten girmez).
    func stepAside() { if !model.staysOpen { hide() } }

    func hide() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        model.staysOpen = false
        ignoresMouseEvents = false
        alphaValue = 1
        orderOut(nil)
    }

    override func resignKey() {
        super.resignKey()
        if isVisible, !model.staysOpen, HistoryStore.testRoot == nil { hide() }
    }

    private func handle(_ e: NSEvent) -> Bool {
        let cmd = e.modifierFlags.contains(.command), shift = e.modifierFlags.contains(.shift)
        let item = model.current
        switch e.keyCode {
        case 53: // esc: önce önizleme, sonra arama, sonra panel
            if model.previewing { model.previewing = false } else if !model.picked.isEmpty { model.clearPicked() } else if !model.query.isEmpty { model.query = "" } else { hide() }
            return true
        case 36, 76: if !model.picked.isEmpty { model.copyPicked() } else if let item { model.copy(item) }; return true
        case 123...126 where shift: // ⇧ ile seçimi genişlet
            let from = model.selected
            switch e.keyCode { case 123: model.step(-1); case 124: model.step(1); case 125: model.stepRow(1); default: model.stepRow(-1) }
            if let to = model.current { model.selected = from; model.extend(to: to) }
            return true
        case 123 where !cmd: model.step(-1); return true
        case 124 where !cmd: model.step(1); return true
        case 125: model.stepRow(1); return true
        case 126: model.stepRow(-1); return true
        case 48: // tab: süzgeçler arasında dolaş
            let all = HistoryStore.Filter.allCases
            let i = all.firstIndex(of: model.filter)!
            model.filter = all[(i + (shift ? all.count - 1 : 1)) % all.count]
            return true
        case 49 where model.query.isEmpty || model.previewing:
            if item != nil { model.previewing.toggle() }
            return true
        case 51 where cmd: if !model.picked.isEmpty { model.deletePicked() } else if let item { model.delete(item) }; return true
        default: break
        }
        if cmd, e.charactersIgnoringModifiers?.lowercased() == "a", model.query.isEmpty { model.pickAll(); return true }
        guard cmd, let item else { return false }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "p": HistoryStore.shared.togglePin(item.id)
        case "e" where item.kind == .image: Capture.shared.edit(item)
        case "t" where item.kind == .image: Capture.shared.edit(item, picking: true)
        case "c" where shift: model.copyPath(item)
        case "c": model.picked.isEmpty ? model.copy(item) : model.copyPicked()
        default: return false
        }
        return true
    }
}

/// Duvar kâğıdının rengi panele bulaşmasın diye camın üstüne nötr bir kat
private struct Surface: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        (scheme == .dark ? Color(white: 0.075) : Color(white: 0.97)).opacity(scheme == .dark ? 0.9 : 0.86)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct HistoryView: View {
    @ObservedObject var model: HistoryModel
    @ObservedObject private var prefs = Prefs.shared
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                if model.results.isEmpty { empty } else { grid.opacity(model.previewing ? 0 : 1) }
                if model.previewing, let item = model.current { Preview(item: item).transition(.scale(scale: 0.94).combined(with: .opacity)) }
            }
            .animation(.easeOut(duration: 0.16), value: model.previewing)
            footer
        }
        .frame(width: HistoryModel.width, height: 600)
        .background(Surface())
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 1))
        .onAppear { typing = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in typing = true }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField(L("Ara", "Search"), text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 20, weight: .regular))
                .focused($typing)
            HStack(spacing: 2) {
                ForEach(HistoryStore.Filter.allCases, id: \.self) { f in
                    Button { model.filter = f } label: {
                        Text(name(f))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(model.filter == f ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                            .padding(.horizontal, 11).frame(height: 26)
                            .background(.primary.opacity(model.filter == f ? 0.12 : 0), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            if model.staysOpen {
                FootButton(symbol: "xmark", help: L("Kapat", "Close")) { HistoryPanel.shared.hide() }
            }
        }
        .padding(.leading, 22).padding(.trailing, 16)
        .frame(height: 62)
    }

    private func name(_ f: HistoryStore.Filter) -> String {
        switch f {
        case .all: return L("Tümü", "All")
        case .images: return L("Görüntüler", "Images")
        case .texts: return L("Yazılar", "Texts")
        case .pinned: return L("Sabitler", "Pinned")
        }
    }

    private var grid: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: HistoryModel.gap) {
                    ForEach(model.rows) { row in
                        if let title = row.title {
                            Text(title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(height: row.height, alignment: .bottomLeading)
                        } else {
                            HStack(spacing: HistoryModel.gap) {
                                ForEach(row.cells) { cell in
                                    Card(item: cell.item, selected: model.picked.isEmpty && model.selected == cell.id,
                                         picked: model.picked.contains(cell.id), copied: model.justCopied == cell.id, model: model)
                                        .frame(width: cell.width, height: row.height)
                                }
                            }
                            .frame(height: row.height)
                            .id(row.id)
                        }
                    }
                }
                .padding(.horizontal, HistoryModel.inset)
                .padding(.bottom, 14)
            }
            .scrollIndicators(.never)
            .onChange(of: model.selected) { _, id in
                guard let row = model.rows.first(where: { $0.cells.contains { $0.id == id } }) else { return }
                if row.id == model.rows.first(where: { $0.title == nil })?.id {
                    scroll.scrollTo(row.id, anchor: .bottom)
                } else {
                    withAnimation(.easeOut(duration: 0.14)) { scroll.scrollTo(row.id) }
                }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: model.query.isEmpty ? "square.dashed" : "magnifyingglass")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(.tertiary)
            if model.query.isEmpty, model.filter == .all, let combo = prefs.hotKeys[.quick] {
                KeyCaps(combo: combo)
            } else {
                Text(L("Sonuç yok", "No results")).font(.system(size: 14)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var footer: some View {
        if !model.picked.isEmpty {
            HStack(spacing: 2) {
                Text(L("\(model.picked.count) seçili", "\(model.picked.count) selected")).font(.system(size: 12.5, weight: .medium)).monospacedDigit()
                Spacer()
                FootButton(symbol: "doc.on.doc", help: L("Kopyala  ↩", "Copy  ↩")) { model.copyPicked() }
                FootButton(symbol: "trash", help: L("Sil  ⌘⌫", "Delete  ⌘⌫")) { model.deletePicked() }
            }
            .padding(.leading, 20).padding(.trailing, 12)
            .frame(height: 48)
            .overlay(alignment: .top) { Color.primary.opacity(0.08).frame(height: 1) }
        } else if let item = model.current {
            HStack(spacing: 9) {
                if let icon = AppIcons.icon(item.bundle) { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
                Text(details(item)).font(.system(size: 12.5)).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                HStack(spacing: 2) {
                    if item.kind == .image {
                        FootButton(symbol: "pencil.tip.crop.circle", help: L("Çiz  ⌘E", "Draw  ⌘E")) { Capture.shared.edit(item) }
                        FootButton(symbol: "text.viewfinder", help: L("Yazı seç  ⌘T", "Select text  ⌘T")) { Capture.shared.edit(item, picking: true) }
                            .disabled(item.text.isEmpty)
                        FootButton(symbol: "link", help: L("Dosya yolunu kopyala  ⇧⌘C", "Copy path  ⇧⌘C")) { model.copyPath(item) }
                    }
                    FootButton(symbol: item.pinned ? "pin.fill" : "pin", help: L("Sabitle  ⌘P", "Pin  ⌘P")) { HistoryStore.shared.togglePin(item.id) }
                    FootButton(symbol: "trash", help: L("Sil  ⌘⌫", "Delete  ⌘⌫")) { model.delete(item) }
                }
            }
            .padding(.leading, 20).padding(.trailing, 12)
            .frame(height: 48)
            .overlay(alignment: .top) { Color.primary.opacity(0.08).frame(height: 1) }
        }
    }

    private func details(_ item: HistoryItem) -> String {
        let f = DateFormatter()
        f.locale = Prefs.shared.locale
        f.timeStyle = .short
        var parts = [f.string(from: item.created)]
        if let app = item.app { parts.insert(app, at: 0) }
        if item.kind == .image { parts.append("\(item.width) × \(item.height)") }
        return parts.joined(separator: "   ")
    }
}

private struct FootButton: View {
    let symbol: String, help: String
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.primary.opacity(enabled ? 0.8 : 0.25))
                .frame(width: 34, height: 30)
                .background(.primary.opacity(hover && enabled ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .onHover { hover = $0 }
        .help(help)
    }
}

private struct Card: View {
    let item: HistoryItem
    let selected: Bool
    let picked: Bool
    let copied: Bool
    let model: HistoryModel
    @State private var thumb: NSImage?
    @State private var hover = false

    private let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.12), lineWidth: 1))
            .overlay(alignment: .topTrailing) {
                if item.pinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(.black.opacity(0.62), in: Circle())
                        .padding(6)
                }
            }
            .overlay(alignment: .topLeading) {
                if picked || copied {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(picked ? .white : .black)
                        .frame(width: 22, height: 22)
                        .background(picked ? Color.accentColor : .white, in: Circle())
                        .shadow(color: .black.opacity(0.35), radius: 3)
                        .padding(6)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.22, bounce: 0.35), value: picked || copied)
            .overlay(shape.inset(by: -3).strokeBorder(Color.accentColor, lineWidth: 3).opacity(selected || picked ? 1 : 0))
            .brightness(hover && !selected ? 0.05 : 0)
            .contentShape(shape)
            .onHover { hover = $0 }
            .overlay(CardMouse(item: item, model: model))
            .accessibilityElement()
            .accessibilityLabel(item.kind == .text ? item.text : L("Ekran görüntüsü", "Screenshot") + " " + item.text.prefix(80))
            .accessibilityAddTraits(selected || picked ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.copy(item) }
    }

    @ViewBuilder private var content: some View {
        if item.kind == .image {
            Color.primary.opacity(0.06)
                .overlay(alignment: .topLeading) {
                    if let img = thumb ?? Thumbs.cached(item.id) {
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                    }
                }
                .task(id: item.id) { thumb = await Thumbs.load(item) }
        } else if let c = HexColor.parse(item.text) {
            Color(nsColor: c.color).overlay {
                Text(item.text.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(c.isLight ? .black : .white)
            }
        } else {
            Text(item.text.prefix(420).trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.system(size: 12))
                .lineSpacing(1.5)
                .foregroundStyle(.primary.opacity(0.88))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(11)
                .background(.primary.opacity(0.07))
        }
    }
}

private struct Preview: View {
    let item: HistoryItem
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if item.kind == .image {
                if let img = image ?? Thumbs.cached(item.id) {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .shadow(color: .black.opacity(0.3), radius: 18, y: 6)
                        .padding(20)
                }
            } else {
                ScrollView {
                    Text(item.text).font(.system(size: 14)).lineSpacing(3).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(28)
                }
            }
        }
        .task(id: item.id) {
            image = nil
            guard let url = item.url else { return }
            image = await Task.detached { NSImage(contentsOf: url) }.value
        }
    }
}

@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]
    static func icon(_ bundle: String?) -> NSImage? {
        guard let bundle else { return nil }
        if let c = cache[bundle] { return c }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
        let i = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundle] = i
        return i
    }
}

/// Kopyalanan "#FF3B30" gibi renkler kartta renk olarak görünür.
struct HexColor {
    let color: NSColor
    let isLight: Bool
    static func parse(_ s: String) -> HexColor? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("#"), t.count == 7, let v = UInt32(t.dropFirst(), radix: 16) else { return nil }
        let r = CGFloat(v >> 16 & 255) / 255, g = CGFloat(v >> 8 & 255) / 255, b = CGFloat(v & 255) / 255
        return HexColor(color: NSColor(srgbRed: r, green: g, blue: b, alpha: 1), isLight: 0.299 * r + 0.587 * g + 0.114 * b > 0.6)
    }
}

struct KeyCaps: View {
    let keys: [String]
    init(keys: [String]) { self.keys = keys }
    init(combo: KeyCombo) { keys = combo.keys }
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, k in
                Text(k)
                    .font(.system(size: 12.5, weight: .medium))
                    .padding(.horizontal, k.count > 1 ? 9 : 0)
                    .frame(minWidth: 25, minHeight: 25)
                    .background(.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
            }
        }
    }
}
