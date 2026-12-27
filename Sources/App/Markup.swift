import AppKit

enum Tool: String, CaseIterable {
    case select, arrow, rect, ellipse, pen, marker, text, step, redact

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .rect: return "rectangle"
        case .ellipse: return "circle"
        case .pen: return "scribble"
        case .marker: return "highlighter"
        case .text: return "textformat"
        case .step: return "1.circle"
        case .redact: return "mosaic"
        }
    }

    var title: String {
        switch self {
        case .select: return L("Seç ve taşı", "Select and move")
        case .arrow: return L("Ok", "Arrow")
        case .rect: return L("Kutu", "Box")
        case .ellipse: return L("Daire", "Ellipse")
        case .pen: return L("Kalem", "Pen")
        case .marker: return L("Fosforlu", "Highlighter")
        case .text: return L("Yazı", "Text")
        case .step: return L("Numara", "Number")
        case .redact: return L("Gizle", "Redact")
        }
    }

    var key: String {
        switch self {
        case .select: return "v"
        case .arrow: return "a"
        case .rect: return "r"
        case .ellipse: return "o"
        case .pen: return "p"
        case .marker: return "h"
        case .text: return "t"
        case .step: return "n"
        case .redact: return "b"
        }
    }
}

enum Ink {
    static let all: [NSColor] = [
        NSColor(srgbRed: 1.00, green: 0.23, blue: 0.19, alpha: 1),
        NSColor(srgbRed: 1.00, green: 0.84, blue: 0.04, alpha: 1),
        NSColor(srgbRed: 0.19, green: 0.82, blue: 0.35, alpha: 1),
        NSColor(srgbRed: 0.04, green: 0.52, blue: 1.00, alpha: 1),
        NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1),
        NSColor(srgbRed: 0.07, green: 0.07, blue: 0.07, alpha: 1),
    ]
    /// Rengin üstüne yazılan yazı: sarı ve beyazda siyah
    static func contrast(_ i: Int) -> NSColor { i == 1 || i == 4 ? .black : .white }
}

struct Markup: Identifiable, Equatable {
    let id = UUID()
    var tool: Tool
    var points: [CGPoint]
    var color: Int
    var size: Int
    var text = ""
    var number = 0

    var stroke: CGFloat { [2.5, 4, 7][size] }
    var fontSize: CGFloat { [15, 21, 32][size] }
    var stepSize: CGFloat { [24, 32, 44][size] }
    static let textPad = CGSize(width: 9, height: 5)

    var ink: NSColor { Ink.all[color] }
    var font: NSFont { .systemFont(ofSize: fontSize, weight: .semibold) }

    var attributed: NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: Ink.contrast(color)])
    }

    /// İlk ve son noktanın belirlediği dikdörtgen
    var box: CGRect {
        guard let a = points.first, let b = points.last else { return .zero }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    var bounds: CGRect {
        guard let p = points.first else { return .zero }
        switch tool {
        case .text:
            let s = attributed.size()
            return CGRect(x: p.x, y: p.y, width: ceil(s.width) + Self.textPad.width * 2,
                          height: ceil(s.height) + Self.textPad.height * 2)
        case .step:
            return CGRect(x: p.x - stepSize / 2, y: p.y - stepSize / 2, width: stepSize, height: stepSize)
        case .pen, .marker:
            let xs = points.map(\.x), ys = points.map(\.y)
            return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
                .insetBy(dx: -stroke, dy: -stroke)
        default: return box.insetBy(dx: -stroke, dy: -stroke)
        }
    }

    func hit(_ p: CGPoint) -> Bool {
        switch tool {
        case .text, .step, .redact: return bounds.insetBy(dx: -4, dy: -4).contains(p)
        case .rect: return path.copy(strokingWithWidth: stroke + 14, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(p)
        case .ellipse: return path.copy(strokingWithWidth: stroke + 14, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(p)
        case .arrow:
            let line = CGMutablePath()
            line.addLines(between: [points.first ?? .zero, points.last ?? .zero])
            return line.copy(strokingWithWidth: stroke * 3 + 12, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(p)
        case .pen, .marker:
            return path.copy(strokingWithWidth: stroke + 14, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(p)
        case .select: return false
        }
    }

    mutating func move(_ d: CGSize) {
        points = points.map { CGPoint(x: $0.x + d.width, y: $0.y + d.height) }
    }

    /// Yanlışlıkla tıklamayla oluşan boş şekil
    var isEmpty: Bool {
        switch tool {
        case .text: return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .step: return false
        case .pen, .marker: return points.count < 2
        case .arrow: return hypot(box.width, box.height) < 6
        default: return box.width < 4 || box.height < 4
        }
    }

    var path: CGPath {
        let p = CGMutablePath()
        switch tool {
        case .rect:
            let r = min(stroke * 1.6, box.width / 2, box.height / 2)
            p.addRoundedRect(in: box, cornerWidth: r, cornerHeight: r)
        case .ellipse: p.addEllipse(in: box)
        case .pen, .marker:
            guard let first = points.first else { break }
            p.move(to: first)
            for i in 1..<max(1, points.count) { // ara noktalardan geçen yumuşak eğri
                let a = points[i - 1], b = points[i]
                p.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
            }
            if let last = points.last { p.addLine(to: last) }
        case .arrow: return arrowPath
        default: p.addRect(box)
        }
        return p
    }

    /// Kuyruktan uca kalınlaşan, tek parça ok
    private var arrowPath: CGPath {
        let p = CGMutablePath()
        guard let a = points.first, let b = points.last else { return p }
        let len = max(hypot(b.x - a.x, b.y - a.y), 0.01)
        let u = CGVector(dx: (b.x - a.x) / len, dy: (b.y - a.y) / len)
        let n = CGVector(dx: -u.dy, dy: u.dx)
        let head = min(stroke * 4.4 + 6, len)
        let wing = head * 0.5
        let neck = head * 0.86 // başın arkası hafif içeri çekik
        func at(_ along: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: a.x + u.dx * along + n.dx * side, y: a.y + u.dy * along + n.dy * side)
        }
        p.move(to: at(0, stroke * 0.18))
        p.addLine(to: at(len - neck, stroke * 0.62))
        p.addLine(to: at(len - head, wing))
        p.addLine(to: b)
        p.addLine(to: at(len - head, -wing))
        p.addLine(to: at(len - neck, -stroke * 0.62))
        p.addLine(to: at(0, -stroke * 0.18))
        p.closeSubpath()
        return p
    }
}

/// Aynı çizim kodu hem ekrandaki önizlemede hem kaydedilen görüntüde çalışır.
struct MarkupRenderer {
    let base: CGImage
    /// Görüntünün, çizimlerin koordinat sistemindeki yeri (y aşağı doğru)
    let frame: CGRect
    var pixelScale: CGFloat { CGFloat(base.width) / frame.width }

    func pixels(_ r: CGRect) -> CGRect {
        CGRect(x: (r.minX - frame.minX) * pixelScale, y: (r.minY - frame.minY) * pixelScale,
               width: r.width * pixelScale, height: r.height * pixelScale)
            .integral.intersection(CGRect(x: 0, y: 0, width: base.width, height: base.height))
    }

    func draw(_ list: [Markup], in ctx: CGContext, shadowScale: CGFloat) {
        // Gizleme her zaman en altta: üstüne konan ok ve yazı görünür kalsın.
        for m in list where m.tool == .redact { drawRedaction(m, in: ctx) }
        for m in list where m.tool != .redact { draw(m, in: ctx, shadowScale: shadowScale) }
    }

    private func draw(_ m: Markup, in ctx: CGContext, shadowScale: CGFloat) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if m.tool != .marker {
            ctx.setShadow(offset: CGSize(width: 0, height: -1 * shadowScale), blur: 4 * shadowScale,
                          color: CGColor(gray: 0, alpha: 0.32))
        }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(m.ink.cgColor)
        ctx.setFillColor(m.ink.cgColor)
        switch m.tool {
        case .rect, .ellipse, .pen:
            ctx.setLineWidth(m.stroke)
            ctx.addPath(m.path)
            ctx.strokePath()
        case .marker:
            ctx.setAlpha(0.42)
            ctx.setLineWidth(m.stroke * 4.5)
            ctx.addPath(m.path)
            ctx.strokePath()
        case .arrow:
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setLineWidth(1.6)
            ctx.addPath(m.path)
            ctx.drawPath(using: .fillStroke)
            ctx.endTransparencyLayer()
        case .text:
            let r = m.bounds
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: 7, cornerHeight: 7, transform: nil))
            ctx.fillPath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            m.attributed.draw(at: CGPoint(x: r.minX + Markup.textPad.width, y: r.minY + Markup.textPad.height))
        case .step:
            let r = m.bounds
            ctx.fillEllipse(in: r)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            let s = NSAttributedString(string: "\(m.number)", attributes: [
                .font: NSFont.systemFont(ofSize: m.stepSize * 0.54, weight: .bold),
                .foregroundColor: Ink.contrast(m.color),
            ])
            let size = s.size()
            s.draw(at: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2))
        case .select, .redact: break
        }
    }

    /// Alanı iri karelere indirger. Yazı geri çıkarılamasın diye kare boyu
    /// satır yüksekliğinden küçük tutulmaz.
    private func drawRedaction(_ m: Markup, in ctx: CGContext) {
        let r = m.box.intersection(frame)
        let px = pixels(r)
        guard px.width >= 1, px.height >= 1, let crop = base.cropping(to: px) else { return }
        let block: CGFloat = [12, 16, 24][m.size]
        let w = max(1, Int((r.width / block).rounded())), h = max(1, Int((r.height / block).rounded()))
        guard let small = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        small.interpolationQuality = .medium
        small.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let mosaic = small.makeImage() else { return }
        ctx.saveGState()
        ctx.interpolationQuality = .none
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(mosaic, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
    }

    func export(_ selection: CGRect, _ list: [Markup]) -> CGImage? {
        let px = pixels(selection)
        guard px.width >= 1, px.height >= 1, let crop = base.cropping(to: px) else { return nil }
        guard !list.isEmpty else { return crop }
        guard let ctx = CGContext(data: nil, width: Int(px.width), height: Int(px.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(crop, in: CGRect(origin: .zero, size: px.size))
        ctx.translateBy(x: 0, y: px.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -px.minX, y: -px.minY)
        ctx.scaleBy(x: pixelScale, y: pixelScale)
        ctx.translateBy(x: -frame.minX, y: -frame.minY)
        let old = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        draw(list, in: ctx, shadowScale: pixelScale)
        NSGraphicsContext.current = old
        return ctx.makeImage()
    }
}
