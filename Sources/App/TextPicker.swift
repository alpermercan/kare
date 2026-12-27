import AppKit
import SwiftUI
import Vision

/// Ekrandan okunan bir satır; her harfin yaklaşık yeri bilinir.
struct PickLine {
    let chars: [Character]
    /// Harf sınırları, soldan sağa; sayısı harf sayısından bir fazla
    let edges: [CGFloat]
    let rect: CGRect
    var block = 0

    func index(at x: CGFloat) -> Int {
        edges.indices.min { abs(edges[$0] - x) < abs(edges[$1] - x) } ?? 0
    }

    func rect(_ r: Range<Int>) -> CGRect {
        CGRect(x: edges[r.lowerBound], y: rect.minY, width: edges[r.upperBound] - edges[r.lowerBound], height: rect.height)
    }

    var words: [Range<Int>] {
        var out: [Range<Int>] = [], start: Int?
        for (i, c) in chars.enumerated() {
            if c.isWhitespace { if let s = start { out.append(s..<i); start = nil } } else if start == nil { start = i }
        }
        if let s = start { out.append(s..<chars.count) }
        return out
    }
}

/// Seçim kuralları; ekrandan bağımsız olduğu için ayrıca sınanır.
struct PickText {
    private(set) var lines: [PickLine]
    typealias Selection = [Int: Range<Int>]
    struct Caret { let line: Int, index: Int }

    init(lines: [PickLine]) {
        // Yukarıdan aşağı, soldan sağa
        self.lines = lines.sorted { $0.rect.midY == $1.rect.midY ? $0.rect.minX < $1.rect.minX : $0.rect.midY < $1.rect.midY }
        findBlocks()
    }

    /// Alt alta duran, hizası ve boyu benzer satırlar tek bloktur. Böylece yan
    /// yana iki sütunda birini seçerken öteki karışmaz.
    private mutating func findBlocks() {
        var parent = Array(lines.indices)
        func root(_ i: Int) -> Int { var i = i; while parent[i] != i { i = parent[i] }; return i }
        for j in lines.indices {
            let b = lines[j].rect
            var best: (Int, CGFloat)?
            for i in lines.indices where i != j {
                let a = lines[i].rect
                let h = min(a.height, b.height), gap = b.minY - a.maxY
                guard b.midY > a.midY, gap > -h * 0.5, gap < h * 1.3, max(a.height, b.height) < h * 1.7 else { continue }
                let overlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
                guard overlap > 0, abs(a.minX - b.minX) < h * 1.5 || overlap > min(a.width, b.width) * 0.7 else { continue }
                if best == nil || gap < best!.1 { best = (i, gap) }
            }
            if let best { parent[root(j)] = root(best.0) }
        }
        for i in lines.indices { lines[i].block = root(i) }
    }

    func line(at p: CGPoint) -> Int? {
        lines.indices.filter { lines[$0].rect.insetBy(dx: -4, dy: -3).contains(p) }
            .min { abs(lines[$0].rect.midY - p.y) < abs(lines[$1].rect.midY - p.y) }
    }

    func caret(at p: CGPoint) -> Caret? { line(at: p).map { Caret(line: $0, index: lines[$0].index(at: p.x)) } }

    func word(at p: CGPoint) -> Selection {
        guard let c = line(at: p), let w = lines[c].words.min(by: { distance(lines[c].rect($0), p.x) < distance(lines[c].rect($1), p.x) }) else { return [:] }
        return [c: w]
    }

    private func distance(_ r: CGRect, _ x: CGFloat) -> CGFloat { x < r.minX ? r.minX - x : max(0, x - r.maxX) }

    func wholeLine(at p: CGPoint) -> Selection { line(at: p).map { [$0: 0..<lines[$0].chars.count] } ?? [:] }
    var everything: Selection { Dictionary(uniqueKeysWithValues: lines.indices.map { ($0, 0..<lines[$0].chars.count) }) }

    /// Yazıdan başlayan sürükleme: aynı bloktaysa metin gibi akar, başka bloğa
    /// geçerse aradaki dikdörtgeni alır.
    func drag(from a: Caret, start: CGPoint, to p: CGPoint) -> Selection {
        let block = lines[a.line].block
        if let other = line(at: p), lines[other].block != block { return marquee(rect(start, p)) }
        let mates = lines.indices.filter { lines[$0].block == block }
        guard let near = mates.min(by: { vertical($0, p) < vertical($1, p) }) else { return [:] }
        let last = lines[mates.last!].rect, first = lines[mates.first!].rect
        let index = p.y > last.maxY ? lines[near].chars.count : p.y < first.minY ? 0 : lines[near].index(at: p.x)
        let b = Caret(line: near, index: index)
        let (lo, hi) = (a.line, a.index) <= (b.line, b.index) ? (a, b) : (b, a)
        var out: Selection = [:]
        for i in mates where i >= lo.line && i <= hi.line {
            let from = i == lo.line ? lo.index : 0, to = i == hi.line ? hi.index : lines[i].chars.count
            if from < to { out[i] = from..<to }
        }
        return out
    }

    private func vertical(_ i: Int, _ p: CGPoint) -> CGFloat {
        let r = lines[i].rect
        return p.y < r.minY ? r.minY - p.y : max(0, p.y - r.maxY)
    }

    /// Boşluktan başlayan sürükleme: dikdörtgene giren kelimeler
    func marquee(_ box: CGRect) -> Selection {
        var out: Selection = [:]
        for (i, l) in lines.enumerated() {
            guard min(l.rect.maxY, box.maxY) - max(l.rect.minY, box.minY) > l.rect.height * 0.3 else { continue }
            let hit = l.words.filter { w in
                let r = l.rect(w)
                return min(r.maxX, box.maxX) - max(r.minX, box.minX) > r.width * 0.35
            }
            if let f = hit.first, let e = hit.last { out[i] = f.lowerBound..<e.upperBound }
        }
        return out
    }

    func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// Yan yana sütunlar sekmeyle ayrılır; tabloya yapıştırınca hücrelerine oturur.
    func text(_ s: Selection) -> String {
        var rows: [[(CGRect, String)]] = []
        let blocks = Set(s.keys.map { lines[$0].block })
        for i in s.keys.sorted() {
            let piece = (lines[i].rect(s[i]!), String(lines[i].chars[s[i]!]))
            if blocks.count > 1, let r = rows.last?.first?.0, abs(r.midY - piece.0.midY) < min(r.height, piece.0.height) * 0.6 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { row in
            var out = "", end: CGFloat?
            for (r, t) in row.sorted(by: { $0.0.minX < $1.0.minX }) {
                if let end { out += r.minX - end > r.height * 1.6 ? "\t" : " " }
                out += t
                end = r.maxX
            }
            return out
        }.joined(separator: "\n")
    }
}

extension OCR {
    /// Satırları harf yerleriyle birlikte verir. `frame`: görüntünün görünümdeki yeri (y aşağı)
    static func lines(_ image: CGImage, in frame: CGRect) async -> [PickLine] {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["tr-TR", "en-US"]
                request.usesLanguageCorrection = true
                try? VNImageRequestHandler(cgImage: image).perform([request])
                func place(_ b: CGRect) -> CGRect {
                    CGRect(x: frame.minX + b.minX * frame.width, y: frame.minY + (1 - b.maxY) * frame.height,
                           width: b.width * frame.width, height: b.height * frame.height)
                }
                done.resume(returning: (request.results ?? []).compactMap { o in
                    guard let best = o.topCandidates(1).first, !best.string.isEmpty else { return nil }
                    return line(best, place(o.boundingBox), place)
                })
            }
        }
    }

    /// Vision kelime kutusu verir; kelime içindeki harfler yazı tipi oranlarıyla yerleştirilir.
    private static func line(_ t: VNRecognizedText, _ box: CGRect, _ place: (CGRect) -> CGRect) -> PickLine {
        let s = t.string, chars = Array(s)
        var edges = [CGFloat](repeating: .nan, count: chars.count + 1)
        edges[0] = box.minX
        edges[chars.count] = box.maxX
        let font = NSFont.systemFont(ofSize: 20)
        var i = s.startIndex, n = 0
        while i < s.endIndex {
            guard !s[i].isWhitespace else { i = s.index(after: i); n += 1; continue }
            let end = s[i...].firstIndex(where: \.isWhitespace) ?? s.endIndex
            let count = s.distance(from: i, to: end)
            if let b = try? t.boundingBox(for: i..<end)?.boundingBox {
                let r = place(b)
                let widths = s[i..<end].map { (String($0) as NSString).size(withAttributes: [.font: font]).width }
                let sum = max(widths.reduce(0, +), 0.01)
                var x = r.minX
                for (k, w) in widths.enumerated() { edges[n + k] = x; x += w / sum * r.width }
                edges[n + count] = r.maxX
            }
            i = end
            n += count
        }
        var last = 0 // bilinmeyen sınırlar iki komşunun arasına eşit dağılır
        for k in 1...chars.count where !edges[k].isNaN {
            for m in (last + 1)..<max(k, last + 1) { edges[m] = edges[last] + (edges[k] - edges[last]) * CGFloat(m - last) / CGFloat(k - last) }
            edges[k] = max(edges[k], edges[last])
            last = k
        }
        return PickLine(chars: chars, edges: edges, rect: box)
    }
}

/// Donmuş ekrandaki yazıyı metin gibi seçtirir. Ekran kararır, yazılar aydınlık kalır.
@MainActor
final class TextPickView: NSView {
    private let image: CGImage
    private let imageFrame: CGRect
    var onFinish: (String?, CGPoint) -> Void = { _, _ in }

    private let back = NonHitView(), dim = NonHitView(), bright = NonHitView(), marks = NonHitView(flipped: true)
    private let lightMask = CAShapeLayer(), highlight = CAShapeLayer(), marqueeLayer = CAShapeLayer()
    private var bar: NSView?
    private(set) var content: PickText?
    private(set) var selection: PickText.Selection = [:]
    private var start: CGPoint = .zero
    private var anchor: PickText.Caret?
    private var dragging = false
    private var finished = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(frame: CGRect, image: CGImage, imageFrame: CGRect? = nil) {
        self.image = image
        self.imageFrame = imageFrame ?? CGRect(origin: .zero, size: frame.size)
        super.init(frame: CGRect(origin: .zero, size: frame.size))
        wantsLayer = true
        if imageFrame != nil { layer?.backgroundColor = CGColor(gray: 0, alpha: 0.72) }
        for v in [back, dim, bright, marks] as [NSView] {
            v.wantsLayer = true
            v.frame = v === marks ? bounds : self.imageFrame
            addSubview(v)
        }
        for v in [back, bright] as [NSView] {
            v.layer?.contents = image
            v.layer?.contentsGravity = .resize
        }
        dim.layer?.backgroundColor = CGColor(gray: 0, alpha: 0.5)
        lightMask.fillColor = .white
        bright.layer?.mask = lightMask
        bright.alphaValue = 0
        highlight.fillColor = NSColor.systemBlue.withAlphaComponent(0.36).cgColor
        marqueeLayer.fillColor = CGColor(gray: 1, alpha: 0.06)
        marqueeLayer.strokeColor = CGColor(gray: 1, alpha: 0.8)
        marqueeLayer.lineWidth = 1
        marks.layer?.addSublayer(highlight)
        marks.layer?.addSublayer(marqueeLayer)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Yazıları okur; yazı yoksa `false`
    func load() async -> Bool {
        let found = await OCR.lines(image, in: imageFrame)
        guard !found.isEmpty else { return false }
        let c = PickText(lines: found)
        content = c
        let p = CGMutablePath()
        for l in c.lines { // maske, y ekseni yukarı bakan katmanda
            let r = l.rect.insetBy(dx: -6, dy: -4)
            let local = CGRect(x: r.minX - imageFrame.minX, y: imageFrame.maxY - r.maxY, width: r.width, height: r.height)
            p.addPath(CGPath(roundedRect: local, cornerWidth: min(6, local.height / 2), cornerHeight: min(6, local.height / 2), transform: nil))
        }
        lightMask.path = p
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; bright.animator().alphaValue = 1 }, completionHandler: nil)
        return true
    }

    // MARK: Fare

    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    override func mouseMoved(with e: NSEvent) {
        let p = point(e)
        if let bar, bar.frame.contains(p) { return NSCursor.arrow.set() }
        (content?.line(at: p) != nil ? NSCursor.iBeam : .crosshair).set()
    }

    override func mouseDown(with e: NSEvent) {
        let p = point(e)
        window?.makeKey()
        guard let content else { return }
        removeBar()
        dragging = false
        if e.modifierFlags.contains(.shift), let anchor { return select(content.drag(from: anchor, start: start, to: p)) }
        start = p
        anchor = content.caret(at: p)
        switch e.clickCount {
        case 2: select(content.word(at: p))
        case 3...: select(content.wholeLine(at: p))
        default: select([:])
        }
    }

    override func mouseDragged(with e: NSEvent) {
        let p = point(e)
        guard let content, dragging || hypot(p.x - start.x, p.y - start.y) > 3 else { return }
        dragging = true
        if let anchor {
            select(content.drag(from: anchor, start: start, to: p))
        } else {
            let box = content.rect(start, p)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            marqueeLayer.path = CGPath(rect: box, transform: nil)
            CATransaction.commit()
            select(content.marquee(box))
        }
    }

    override func mouseUp(with e: NSEvent) {
        marqueeLayer.path = nil
        dragging = false
        showBar()
    }

    override func rightMouseDown(with e: NSEvent) { finish(nil) }

    // MARK: Klavye

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard e.modifierFlags.contains(.command) else { return super.performKeyEquivalent(with: e) }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "c": copySelection()
        case "a":
            guard let content else { return true }
            removeBar()
            select(content.everything)
            showBar()
        default: return super.performKeyEquivalent(with: e)
        }
        return true
    }

    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 53: finish(nil)
        case 36, 76: copySelection()
        default: break
        }
    }

    // MARK: Seçim

    private func select(_ s: PickText.Selection) {
        selection = s
        let p = CGMutablePath()
        if let content {
            for (i, r) in s {
                p.addPath(CGPath(roundedRect: content.lines[i].rect(r).insetBy(dx: -2, dy: -2), cornerWidth: 3, cornerHeight: 3, transform: nil))
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlight.path = p
        CATransaction.commit()
    }

    private func showBar() {
        guard let content, !selection.isEmpty else { return }
        let area = selection.map { content.lines[$0].rect($1) }.reduce(CGRect.null) { $0.union($1) }
        let host = FirstMouseHost(rootView: PickBar { [weak self] in self?.copySelection() })
        let size = host.fittingSize
        var y = area.maxY + 10
        if y + size.height > bounds.maxY - 10 { y = area.minY - 10 - size.height }
        if y < 34 { y = min(area.maxY, bounds.maxY) - size.height - 14 }
        host.frame = CGRect(x: min(max(area.midX - size.width / 2, 10), bounds.maxX - 10 - size.width).rounded(), y: y.rounded(),
                            width: size.width, height: size.height)
        addSubview(host)
        bar = host
    }

    private func removeBar() {
        bar?.removeFromSuperview()
        bar = nil
    }

    private func copySelection() {
        guard let content, !selection.isEmpty else { return NSSound.beep() }
        finish(content.text(selection))
    }

    private func finish(_ text: String?) {
        guard !finished else { return }
        finished = true
        let first = selection.keys.min().flatMap { i in content.map { $0.lines[i].rect } }
        onFinish(text, CGPoint(x: first?.midX ?? 0, y: first?.midY ?? 0))
    }

    #if DEBUG
    var testFrame: CGRect { imageFrame }
    func testSelect(_ s: PickText.Selection) { select(s); showBar() }
    #endif
}

final class NonHitView: NSView {
    private let topDown: Bool
    init(flipped: Bool = false) { topDown = flipped; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { topDown }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct PickBar: View {
    let copy: () -> Void
    var body: some View {
        Button(action: copy) {
            Text(L("Kopyala", "Copy"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 16)
                .frame(height: 30)
                .background(.white, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .padding(4)
        .barSurface()
        .fixedSize()
    }
}
