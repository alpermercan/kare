import AppKit
import SwiftUI

/// Kartın tıklama, çoklu seçim, sağ tık ve sürükleme davranışı.
/// SwiftUI tek seferde yalnız bir öğe sürükleyebildiği için AppKit ile yazıldı.
struct CardMouse: NSViewRepresentable {
    let item: HistoryItem
    let model: HistoryModel

    func makeNSView(context: Context) -> CardMouseView { CardMouseView() }
    func updateNSView(_ v: CardMouseView, context: Context) {
        v.item = item
        v.model = model
    }
}

final class CardMouseView: NSView, NSDraggingSource {
    var item: HistoryItem!
    weak var model: HistoryModel?
    private var down: NSPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with e: NSEvent) { down = e.locationInWindow }

    override func mouseUp(with e: NSEvent) {
        guard down != nil, let model else { return }
        down = nil
        if e.modifierFlags.contains(.command) { model.toggle(item) }
        else if e.modifierFlags.contains(.shift) { model.extend(to: item) }
        else { model.copy(item) }
    }

    override func mouseDragged(with e: NSEvent) {
        guard let d = down, let model, hypot(e.locationInWindow.x - d.x, e.locationInWindow.y - d.y) > 4 else { return }
        down = nil
        // Seçililerden biri sürükleniyorsa hepsi gider, değilse yalnız bu kart.
        let items = model.dragItems(from: item)
        let drags = items.enumerated().compactMap { i, it -> NSDraggingItem? in
            guard let writer = Self.writer(it) else { return nil }
            let drag = NSDraggingItem(pasteboardWriter: writer)
            let picture = Thumbs.cached(it.id) ?? Self.textCard(it)
            let k = min(1, 190 / max(picture.size.width, 1), 130 / max(picture.size.height, 1))
            let size = NSSize(width: picture.size.width * k, height: picture.size.height * k)
            let p = convert(e.locationInWindow, from: nil)
            drag.setDraggingFrame(NSRect(x: p.x - size.width / 2 + CGFloat(i) * 6, y: p.y - size.height / 2 - CGFloat(i) * 6,
                                         width: size.width, height: size.height), contents: picture)
            return drag
        }
        guard !drags.isEmpty else { return NSSound.beep() }
        HistoryPanel.shared.dragBegan()
        let session = beginDraggingSession(with: drags, event: e, source: self)
        session.draggingFormation = drags.count > 1 ? .stack : .none
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    /// Görüntü dosya olarak, yazı metin olarak bırakılır.
    static func writer(_ item: HistoryItem) -> NSPasteboardWriting? {
        guard item.kind == .image else { return item.text as NSString }
        guard let url = item.url, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url as NSURL
    }

    private static func textCard(_ item: HistoryItem) -> NSImage {
        NSImage(size: NSSize(width: 170, height: 64), flipped: true) { r in
            NSColor(white: 0.14, alpha: 0.96).setFill()
            NSBezierPath(roundedRect: r, xRadius: 10, yRadius: 10).fill()
            (String(item.text.prefix(120)) as NSString).draw(in: r.insetBy(dx: 11, dy: 9), withAttributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.white,
            ])
            return true
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        HistoryPanel.shared.dragEnded(sent: operation != [])
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let model, let item else { return nil }
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ enabled: Bool = true, _ run: @escaping () -> Void) {
            let i = MenuItem(title, symbol: symbol, run: run)
            i.isEnabled = enabled
            menu.addItem(i)
        }
        menu.autoenablesItems = false
        let group = model.dragItems(from: item)
        if group.count > 1 {
            add(L("\(group.count) öğeyi kopyala", "Copy \(group.count) items"), "doc.on.doc") { model.copyPicked() }
            add(L("\(group.count) öğeyi sil", "Delete \(group.count) items"), "trash") { model.deletePicked() }
            return menu
        }
        model.selected = item.id
        let hasText = !item.text.isEmpty
        add(L("Kopyala", "Copy"), "doc.on.doc") { model.copy(item) }
        if item.kind == .image {
            add(L("Çiz", "Draw"), "pencil.tip.crop.circle") { Capture.shared.edit(item) }
            add(L("Yazı seç", "Select text"), "text.viewfinder", hasText) { Capture.shared.edit(item, picking: true) }
            add(L("Bütün yazıyı kopyala", "Copy all text"), "text.alignleft", hasText) { model.copyText(item) }
            add(L("Dosya yolunu kopyala", "Copy file path"), "link") { model.copyPath(item) }
            add(L("Finder'da göster", "Show in Finder"), "folder") {
                if let u = item.url { NSWorkspace.shared.activateFileViewerSelecting([u]) }
            }
        }
        menu.addItem(.separator())
        add(item.pinned ? L("Sabiti kaldır", "Unpin") : L("Sabitle", "Pin"), "pin") { HistoryStore.shared.togglePin(item.id) }
        add(L("Sil", "Delete"), "trash") { model.delete(item) }
        return menu
    }
}
