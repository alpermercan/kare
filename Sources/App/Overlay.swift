import AppKit
import SwiftUI

enum OverlayMode { case quick, draw }

struct OverlayResult {
    enum Action { case copy, save }
    let image: CGImage
    let scale: CGFloat
    /// Seçimin ekrandaki yeri; köşedeki önizleme buradan yola çıkar
    let screenFrame: CGRect
    let app: String?
    let bundle: String?
    let action: Action
}

final class OverlayWindow: NSPanel {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
    }
    override var canBecomeKey: Bool { HistoryStore.testRoot == nil }
}

private class PassiveView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class FlippedPassiveView: PassiveView {
    override var isFlipped: Bool { true }
}

private final class CanvasView: PassiveView {
    var renderer: MarkupRenderer!
    var markups: [Markup] = []
    var clip: CGRect = .zero
    var selected: UUID?
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, !markups.isEmpty else { return }
        ctx.clip(to: clip)
        renderer.draw(markups, in: ctx, shadowScale: window?.backingScaleFactor ?? 2)
        if let m = markups.first(where: { $0.id == selected }) {
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.addPath(CGPath(roundedRect: m.bounds.insetBy(dx: -5, dy: -5), cornerWidth: 5, cornerHeight: 5, transform: nil))
            ctx.setStrokeColor(.white)
            ctx.setLineWidth(1.5)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.strokePath()
        }
    }
}

final class FirstMouseHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class InlineText: NSTextView {
    var onEnd: () -> Void = {}
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53 || (e.keyCode == 36 && !e.modifierFlags.contains(.shift)) { return onEnd() }
        super.keyDown(with: e)
    }
}

/// Bir ekranı kaplayan seçim ve çizim yüzeyi
@MainActor
final class OverlayView: NSView, NSTextViewDelegate {
    private let mode: OverlayMode
    private let renderer: MarkupRenderer
    private let windows: [FrozenScreen.Window]
    let state = EditorState()
    var onFinish: (OverlayResult?) -> Void = { _ in }
    var onEngage: () -> Void = {}
    /// Çizimi bırakıp aynı görüntüde yazı seçmeye geç
    var onPickText: () -> Void = {}

    private let backdrop = PassiveView()
    private let dim = FlippedPassiveView()
    private let dimLayer = CAShapeLayer()
    private let canvas = CanvasView()
    private let chrome = FlippedPassiveView()
    private let border = CAShapeLayer()
    private let brackets = CAShapeLayer()
    private let sizeTag = NSTextField(labelWithString: "")
    private let tagBox = FlippedPassiveView()
    private var bar: NSHostingView<EditorBar>?

    private var selection: CGRect?
    private var hovered: FrozenScreen.Window?
    private var editing = false
    private var finished = false
    private var markups: [Markup] = [] { didSet { canvas.markups = markups; canvas.needsDisplay = true } }
    private var undoStack: [[Markup]] = []
    private var redoStack: [[Markup]] = []
    private var selectedID: UUID? { didSet { canvas.selected = selectedID; canvas.needsDisplay = true } }

    private var textView: InlineText?
    private var textMarkup: Markup?

    private enum Drag {
        case selecting(anchor: CGPoint)
        case resizing(edges: Edges, start: CGRect)
        case movingSelection(from: CGPoint, start: CGRect)
        case drawing
        case movingMarkup(last: CGPoint, before: [Markup])
    }
    private struct Edges: OptionSet { let rawValue: Int; static let l = Edges(rawValue: 1), r = Edges(rawValue: 2), t = Edges(rawValue: 4), b = Edges(rawValue: 8) }
    private var drag: Drag?
    private var downPoint: CGPoint = .zero
    private var spaceHeld = false
    private var lastDrag: CGPoint = .zero

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// `imageFrame` verilirse görüntü ekranın ortasında düzenlenir (geçmişten açma).
    init(frame: CGRect, image: CGImage, imageFrame: CGRect? = nil, windows: [FrozenScreen.Window], mode: OverlayMode) {
        self.mode = mode
        self.windows = windows
        renderer = MarkupRenderer(base: image, frame: imageFrame ?? CGRect(origin: .zero, size: frame.size))
        super.init(frame: CGRect(origin: .zero, size: frame.size))
        wantsLayer = true

        for v in [backdrop, dim, canvas, chrome] as [NSView] {
            v.frame = bounds
            v.wantsLayer = true
            addSubview(v)
        }
        if let imageFrame {
            layer?.backgroundColor = CGColor(gray: 0, alpha: 0.72)
            backdrop.frame = imageFrame
        }
        backdrop.layer?.contents = image
        backdrop.layer?.contentsGravity = .resize
        dimLayer.fillRule = .evenOdd
        dimLayer.fillColor = CGColor(gray: 0, alpha: imageFrame == nil ? 0.44 : 0.6)
        dim.layer?.addSublayer(dimLayer)
        canvas.renderer = renderer

        border.fillColor = nil
        border.strokeColor = CGColor(gray: 1, alpha: 0.95)
        border.lineWidth = 1
        brackets.fillColor = nil
        brackets.strokeColor = .white
        brackets.lineWidth = 3
        brackets.lineCap = .round
        brackets.lineJoin = .round
        for l in [border, brackets] {
            l.shadowColor = .black
            l.shadowOpacity = 0.35
            l.shadowRadius = 2
            l.shadowOffset = .zero
            chrome.layer?.addSublayer(l)
        }
        sizeTag.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        sizeTag.textColor = .white
        tagBox.wantsLayer = true
        tagBox.layer?.backgroundColor = CGColor(gray: 0.09, alpha: 0.94)
        tagBox.layer?.cornerRadius = 6
        tagBox.layer?.cornerCurve = .continuous
        tagBox.addSubview(sizeTag)
        tagBox.isHidden = true
        chrome.addSubview(tagBox)

        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self))
        state.onStyle = { [weak self] in self?.applyStyle() }
        state.undo = { [weak self] in self?.undo() }
        state.copy = { [weak self] in self?.finish(.copy) }
        state.save = { [weak self] in self?.finish(.save) }
        state.readText = { [weak self] in self?.onPickText() }
        state.cancel = { [weak self] in self?.onFinish(nil) }

        if let imageFrame {
            selection = imageFrame
            startEditing()
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    func fadeIn() {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 0
        a.duration = 0.14
        dimLayer.add(a, forKey: nil)
    }

    // MARK: Görünüm

    private func refresh() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let hole = selection ?? hovered?.frame
        let p = CGMutablePath()
        p.addRect(bounds)
        if let hole { p.addRect(hole) }
        dimLayer.path = p

        if let hole {
            border.path = CGPath(rect: hole.insetBy(dx: -0.5, dy: -0.5), transform: nil)
            border.isHidden = false
        } else {
            border.isHidden = true
        }
        if editing, let s = selection {
            brackets.path = bracketPath(s)
            brackets.isHidden = false
        } else {
            brackets.isHidden = true
        }
        canvas.clip = selection ?? .zero
        canvas.needsDisplay = true
        CATransaction.commit()
        placeTag()
        placeBar()
    }

    private func bracketPath(_ s: CGRect) -> CGPath {
        let p = CGMutablePath()
        let r = s.insetBy(dx: -2, dy: -2)
        let c = min(16, s.width / 3, s.height / 3)
        for (x, y, dx, dy) in [(r.minX, r.minY, c, c), (r.maxX, r.minY, -c, c), (r.maxX, r.maxY, -c, -c), (r.minX, r.maxY, c, -c)] {
            p.move(to: CGPoint(x: x, y: y + dy))
            p.addLine(to: CGPoint(x: x, y: y))
            p.addLine(to: CGPoint(x: x + dx, y: y))
        }
        if s.width > 90 {
            for y in [r.minY, r.maxY] { p.move(to: CGPoint(x: r.midX - 9, y: y)); p.addLine(to: CGPoint(x: r.midX + 9, y: y)) }
        }
        if s.height > 90 {
            for x in [r.minX, r.maxX] { p.move(to: CGPoint(x: x, y: r.midY - 9)); p.addLine(to: CGPoint(x: x, y: r.midY + 9)) }
        }
        return p
    }

    private func placeTag() {
        var show = false
        if let s = selection, let drag {
            switch drag {
            case .selecting, .resizing: show = s.width > 1
            default: break
            }
        }
        tagBox.isHidden = !show
        guard show, let s = selection else { return }
        let px = renderer.pixels(s)
        sizeTag.stringValue = "\(Int(px.width)) × \(Int(px.height))"
        sizeTag.sizeToFit()
        let size = CGSize(width: sizeTag.frame.width + 12, height: 21)
        sizeTag.frame.origin = CGPoint(x: 6, y: (size.height - sizeTag.frame.height) / 2)
        var o = CGPoint(x: s.minX, y: s.minY - size.height - 8)
        if o.y < 4 { o.y = s.minY + 8; o.x += 8 }
        tagBox.frame = CGRect(origin: CGPoint(x: min(o.x, bounds.maxX - size.width - 4), y: o.y), size: size)
    }

    private func placeBar() {
        guard let bar, let s = selection else { return }
        if case .selecting = drag { bar.isHidden = true; return }
        if case .resizing = drag { bar.isHidden = true; return }
        bar.isHidden = false
        let size = bar.fittingSize
        let gap: CGFloat = 14, edge: CGFloat = 12
        var y = s.maxY + gap
        if y + size.height > bounds.maxY - edge { y = s.minY - gap - size.height }
        if y < edge + 30 { y = min(s.maxY, bounds.maxY) - gap - size.height } // tam ekran seçim: içeride dur
        let x = min(max(s.midX - size.width / 2, edge), bounds.maxX - edge - size.width)
        bar.frame = CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    private func startEditing() {
        editing = true
        if bar == nil {
            let host = FirstMouseHost(rootView: EditorBar(state: state))
            host.appearance = NSAppearance(named: .darkAqua)
            addSubview(host)
            bar = host
        }
    }

    // MARK: Fare

    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    override func mouseEntered(with e: NSEvent) { if !editing { window?.makeKey() } }
    override func mouseExited(with e: NSEvent) {
        if !editing, drag == nil { hovered = nil; refresh() }
    }

    override func mouseMoved(with e: NSEvent) {
        let p = point(e)
        if editing { updateCursor(p); return }
        NSCursor.crosshair.set()
        let w = windows.first { $0.frame.contains(p) }
        if w?.frame != hovered?.frame { hovered = w; refresh() }
    }

    private func updateCursor(_ p: CGPoint) {
        if let bar, !bar.isHidden, bar.frame.contains(p) { return NSCursor.arrow.set() }
        if textView?.superview?.frame.contains(p) == true { return NSCursor.iBeam.set() }
        guard let s = selection else { return NSCursor.crosshair.set() }
        if let e = edges(at: p, of: s) {
            if e == [.l, .t] || e == [.r, .b] { return NSCursor.frameResize(position: .topLeft, directions: .all).setIfAvailable() }
            if e == [.r, .t] || e == [.l, .b] { return NSCursor.frameResize(position: .topRight, directions: .all).setIfAvailable() }
            return (e == .l || e == .r ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).set()
        }
        if nearBorder(p, s) { return NSCursor.openHand.set() }
        if state.tool == .select { return (markups.contains { $0.hit(p) } ? NSCursor.openHand : NSCursor.arrow).set() }
        if state.tool == .text { return NSCursor.iBeam.set() }
        NSCursor.crosshair.set()
    }

    /// Köşeler ve kenar ortalarındaki tutamaçlar
    private func edges(at p: CGPoint, of s: CGRect) -> Edges? {
        let t: CGFloat = 11
        let l = abs(p.x - s.minX) < t, r = abs(p.x - s.maxX) < t, top = abs(p.y - s.minY) < t, b = abs(p.y - s.maxY) < t
        if l && top { return [.l, .t] }
        if r && top { return [.r, .t] }
        if l && b { return [.l, .b] }
        if r && b { return [.r, .b] }
        let mx = abs(p.x - s.midX) < 16, my = abs(p.y - s.midY) < 16
        if my && l { return .l }
        if my && r { return .r }
        if mx && top { return .t }
        if mx && b { return .b }
        return nil
    }

    private func nearBorder(_ p: CGPoint, _ s: CGRect) -> Bool {
        s.insetBy(dx: -6, dy: -6).contains(p) && !s.insetBy(dx: 3, dy: 3).contains(p)
    }

    override func mouseDown(with e: NSEvent) {
        let p = point(e)
        downPoint = p
        lastDrag = p
        onEngage()
        window?.makeKey()
        if textView != nil { endText(); return }
        guard editing, let s = selection else {
            drag = .selecting(anchor: p)
            return
        }
        if let edge = edges(at: p, of: s) { drag = .resizing(edges: edge, start: s); return refresh() }
        if nearBorder(p, s) { drag = .movingSelection(from: p, start: s); return }
        guard s.contains(p) else {
            if markups.isEmpty { drag = .selecting(anchor: p) } // boşluğa sürükle: baştan seç
            return
        }
        beginMark(at: p, clicks: e.clickCount)
    }

    private func beginMark(at p: CGPoint, clicks: Int) {
        let hit = markups.last { $0.hit(p) }
        if let hit, hit.tool == .text, state.tool == .text || (state.tool == .select && clicks == 2) {
            return beginText(hit)
        }
        switch state.tool {
        case .select:
            selectedID = hit?.id
            if hit != nil { drag = .movingMarkup(last: p, before: markups) }
        case .text:
            var m = Markup(tool: .text, points: [p], color: state.color, size: state.size)
            m.points[0].y -= m.fontSize * 0.7
            beginText(m)
        case .step:
            pushUndo()
            let n = (markups.filter { $0.tool == .step }.map(\.number).max() ?? 0) + 1
            markups.append(Markup(tool: .step, points: [p], color: state.color, size: state.size, number: n))
            drag = .drawing
        default:
            pushUndo()
            markups.append(Markup(tool: state.tool, points: [p], color: state.color, size: state.size))
            drag = .drawing
        }
    }

    override func mouseDragged(with e: NSEvent) {
        let p = point(e)
        defer { lastDrag = p }
        let shift = e.modifierFlags.contains(.shift)
        switch drag {
        case .selecting(var anchor):
            guard hypot(p.x - downPoint.x, p.y - downPoint.y) > 3 || selection != nil && !editing else { return }
            if editing { editing = false; bar?.isHidden = true; selection = nil }
            hovered = nil
            if spaceHeld { // boşluk basılıyken seçim taşınır
                anchor.x += p.x - lastDrag.x
                anchor.y += p.y - lastDrag.y
                drag = .selecting(anchor: anchor)
            }
            var w = p.x - anchor.x, h = p.y - anchor.y
            if shift { let m = max(abs(w), abs(h)); w = w < 0 ? -m : m; h = h < 0 ? -m : m }
            selection = snap(CGRect(x: min(anchor.x, anchor.x + w), y: min(anchor.y, anchor.y + h), width: abs(w), height: abs(h)))
            refresh()
        case .resizing(let edge, let start):
            let dx = p.x - downPoint.x, dy = p.y - downPoint.y
            var x0 = start.minX, x1 = start.maxX, y0 = start.minY, y1 = start.maxY
            if edge.contains(.l) { x0 = min(x0 + dx, x1 - 8) }
            if edge.contains(.r) { x1 = max(x1 + dx, x0 + 8) }
            if edge.contains(.t) { y0 = min(y0 + dy, y1 - 8) }
            if edge.contains(.b) { y1 = max(y1 + dy, y0 + 8) }
            selection = snap(CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
            refresh()
        case .movingSelection(let from, let start):
            NSCursor.closedHand.set()
            var r = start.offsetBy(dx: p.x - from.x, dy: p.y - from.y)
            let f = renderer.frame
            r.origin.x = min(max(r.minX, f.minX), f.maxX - r.width)
            r.origin.y = min(max(r.minY, f.minY), f.maxY - r.height)
            selection = snap(r)
            refresh()
        case .drawing:
            guard var m = markups.last else { return }
            switch m.tool {
            case .step: m.points = [p]
            case .pen: m.points.append(p)
            case .marker:
                if shift { m.points = [m.points[0], CGPoint(x: p.x, y: m.points[0].y)] } else { m.points.append(p) }
            default: m.points = [m.points[0], shift ? constrain(p, from: m.points[0], tool: m.tool) : p]
            }
            markups[markups.count - 1] = m
        case .movingMarkup(let last, let before):
            guard let i = markups.firstIndex(where: { $0.id == selectedID }) else { return }
            markups[i].move(CGSize(width: p.x - last.x, height: p.y - last.y))
            drag = .movingMarkup(last: p, before: before)
        case nil: break
        }
    }

    private func constrain(_ p: CGPoint, from a: CGPoint, tool: Tool) -> CGPoint {
        let dx = p.x - a.x, dy = p.y - a.y
        if tool == .arrow { // 45 derecelik adımlar
            let step = CGFloat.pi / 4, len = hypot(dx, dy)
            let ang = (atan2(dy, dx) / step).rounded() * step
            return CGPoint(x: a.x + cos(ang) * len, y: a.y + sin(ang) * len)
        }
        let m = max(abs(dx), abs(dy))
        return CGPoint(x: a.x + (dx < 0 ? -m : m), y: a.y + (dy < 0 ? -m : m))
    }

    override func mouseUp(with e: NSEvent) {
        let current = drag
        drag = nil
        switch current {
        case .selecting:
            if let s = selection, s.width > 3, s.height > 3 {
                selected()
            } else if !editing {
                selection = nil
                if let w = windows.first(where: { $0.frame.contains(downPoint) }) { selection = snap(w.frame); selected() } else { refresh() }
            }
        case .drawing:
            if markups.last?.isEmpty == true { markups.removeLast(); undoStack.removeLast(); state.canUndo = !undoStack.isEmpty }
        case .movingMarkup(_, let before):
            if before != markups { undoStack.append(before); redoStack = []; state.canUndo = true }
        default: break
        }
        if editing { refresh(); updateCursor(point(e)) }
    }

    override func rightMouseDown(with e: NSEvent) { onFinish(nil) }

    private func selected() {
        switch mode {
        case .quick: finish(.copy)
        case .draw:
            startEditing()
            refresh()
        }
    }

    /// Kenarlar fiziksel piksele otursun, görüntü bulanıklaşmasın.
    private func snap(_ r: CGRect) -> CGRect {
        let k = renderer.pixelScale, f = renderer.frame
        func q(_ v: CGFloat, _ o: CGFloat) -> CGFloat { ((v - o) * k).rounded() / k + o }
        let x0 = q(max(r.minX, f.minX), f.minX), y0 = q(max(r.minY, f.minY), f.minY)
        let x1 = q(min(r.maxX, f.maxX), f.minX), y1 = q(min(r.maxY, f.maxY), f.minY)
        return CGRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }

    // MARK: Klavye

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard textView == nil, e.modifierFlags.contains(.command) else { return super.performKeyEquivalent(with: e) }
        let shift = e.modifierFlags.contains(.shift)
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "z": shift ? redo() : undo()
        case "c" where editing: shift ? onPickText() : finish(.copy)
        case "s" where editing: finish(.save)
        case "a":
            selection = renderer.frame
            hovered = nil
            if !editing { selected() } else { refresh() }
        default: return super.performKeyEquivalent(with: e)
        }
        return true
    }

    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 53: return onFinish(nil) // esc
        case 49: spaceHeld = true; return
        case 36, 76: // enter: seçim yoksa bütün ekran
            if editing { return finish(.copy) }
            selection = renderer.frame
            return selected()
        case 51, 117:
            if let id = selectedID { pushUndo(); markups.removeAll { $0.id == id }; selectedID = nil }
            return
        case 123...126 where editing: return nudge(e)
        default: break
        }
        guard editing, let c = e.charactersIgnoringModifiers?.lowercased() else { return }
        if let t = Tool.allCases.first(where: { $0.key == c }) { state.tool = t; if t != .select { selectedID = nil }; return }
        if let n = Int(c), Ink.all.indices.contains(n - 1) { state.color = n - 1 }
    }

    override func keyUp(with e: NSEvent) { if e.keyCode == 49 { spaceHeld = false } }

    private func nudge(_ e: NSEvent) {
        let step: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
        let d: CGSize = [123: CGSize(width: -step, height: 0), 124: CGSize(width: step, height: 0),
                         125: CGSize(width: 0, height: step), 126: CGSize(width: 0, height: -step)][Int(e.keyCode)]!
        if let i = markups.firstIndex(where: { $0.id == selectedID }) {
            pushUndo()
            markups[i].move(d)
        } else if let s = selection {
            let f = renderer.frame
            selection = snap(CGRect(x: min(max(s.minX + d.width, f.minX), f.maxX - s.width),
                                    y: min(max(s.minY + d.height, f.minY), f.maxY - s.height), width: s.width, height: s.height))
            refresh()
        }
    }

    // MARK: Çizimler

    private func pushUndo() {
        undoStack.append(markups)
        redoStack = []
        state.canUndo = true
    }

    private func undo() {
        guard let last = undoStack.popLast() else { return }
        redoStack.append(markups)
        markups = last
        selectedID = nil
        state.canUndo = !undoStack.isEmpty
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(markups)
        markups = next
        state.canUndo = true
    }

    private func applyStyle() {
        if var m = textMarkup {
            m.color = state.color
            m.size = state.size
            textMarkup = m
            styleText()
        } else if let i = markups.firstIndex(where: { $0.id == selectedID }) {
            pushUndo()
            markups[i].color = state.color
            markups[i].size = state.size
        }
    }

    private func beginText(_ m: Markup) {
        pushUndo()
        markups.removeAll { $0.id == m.id }
        textMarkup = m
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 7
        let tv = InlineText(frame: .zero)
        tv.isRichText = false
        tv.drawsBackground = false
        tv.textContainerInset = Markup.textPad
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.size = CGSize(width: 4000, height: 4000)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.string = m.text
        tv.delegate = self
        tv.onEnd = { [weak self] in self?.endText() }
        box.addSubview(tv)
        addSubview(box)
        textView = tv
        styleText()
        window?.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (m.text as NSString).length, length: 0))
    }

    private func styleText() {
        guard let tv = textView, let m = textMarkup else { return }
        tv.font = m.font
        tv.textColor = Ink.contrast(m.color)
        tv.insertionPointColor = Ink.contrast(m.color)
        tv.superview?.layer?.backgroundColor = m.ink.cgColor
        textDidChange(Notification(name: NSText.didChangeNotification))
    }

    func textDidChange(_ notification: Notification) {
        guard let tv = textView, var m = textMarkup else { return }
        m.text = tv.string
        textMarkup = m
        var probe = m
        if probe.text.isEmpty || probe.text.hasSuffix("\n") { probe.text += " " }
        let r = probe.bounds
        tv.superview?.frame = CGRect(x: r.minX, y: r.minY, width: r.width + 2, height: r.height)
        tv.frame = CGRect(x: 0, y: 0, width: r.width + 2, height: r.height)
    }

    private func endText() {
        guard let tv = textView, var m = textMarkup else { return }
        m.text = tv.string
        textView = nil
        textMarkup = nil
        tv.superview?.removeFromSuperview()
        window?.makeFirstResponder(self)
        if !m.isEmpty { markups.append(m) }
        if undoStack.last == markups { undoStack.removeLast(); state.canUndo = !undoStack.isEmpty } // değişiklik yok
    }

    // MARK: Bitiş

    private func finish(_ action: OverlayResult.Action) {
        guard !finished else { return } // kapanırken gelen ikinci tıklama yeni kopya üretmesin
        endText()
        finished = true
        guard let s = selection, let window,
              let image = renderer.export(s, markups) else { return onFinish(nil) }
        let source = windows.first { $0.frame.contains(CGPoint(x: s.midX, y: s.midY)) }
        let inWindow = CGRect(x: s.minX, y: bounds.height - s.maxY, width: s.width, height: s.height)
        onFinish(OverlayResult(image: image, scale: renderer.pixelScale, screenFrame: window.convertToScreen(inWindow),
                               app: source?.app, bundle: source?.bundle, action: action))
    }

    #if DEBUG
    /// Görsel denetim için örnek seçim ve çizimler
    func loadSample(_ s: CGRect, _ list: [Markup]) {
        selection = s
        markups = list
        startEditing()
        state.canUndo = true
        refresh()
    }
    var testSelection: CGRect? { selection }
    var testMarkups: [Markup] { markups }
    var testBarFrame: CGRect? { bar?.frame }
    func exportSample() -> CGImage? { renderer.export(selection ?? bounds, markups) }
    #endif
}

private extension NSCursor {
    enum Corner { case topLeft, topRight }
    enum Directions { case all }
    static func frameResize(position: Corner, directions: Directions) -> NSCursor {
        if #available(macOS 15, *) {
            return NSCursor.frameResize(position: position == .topLeft ? NSCursor.FrameResizePosition.topLeft : .topRight,
                                        directions: NSCursor.FrameResizeDirection.Set.all)
        }
        return .crosshair
    }
    func setIfAvailable() { set() }
}
