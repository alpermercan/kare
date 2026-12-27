// Uygulama simgesini çizer: swift Tools/icon.swift Resources
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rounded(_ r: CGRect, _ c: CGFloat) -> CGPath { CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil) }

func draw(_ px: Int) -> Data {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k = CGFloat(px) / 1024 // gölgeler ölçekten etkilenmez, elle ölçeklenir
    ctx.scaleBy(x: k, y: k)
    func gradient(_ top: CGFloat, _ bottom: CGFloat, _ from: CGFloat, _ to: CGFloat) {
        let g = CGGradient(colorsSpace: space, colors: [CGColor(gray: top, alpha: 1), CGColor(gray: bottom, alpha: 1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 512, y: from), end: CGPoint(x: 512, y: to), options: [])
    }

    let body = rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 186)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12 * k), blur: 28 * k, color: CGColor(gray: 0, alpha: 0.38))
    ctx.addPath(body)
    ctx.setFillColor(CGColor(gray: 0.1, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(body)
    ctx.clip()
    gradient(0.24, 0.06, 924, 100)

    // Kesik çizgili seçim; köşeler bütün, kenar ortalarında tek çizgi
    let l: CGFloat = 250, r: CGFloat = 742, b: CGFloat = 296, t: CGFloat = 788, c: CGFloat = 118
    let sel = CGMutablePath()
    for (x, y, from) in [(r - c, t - c, 0), (l + c, t - c, 90), (l + c, b + c, 180)] as [(CGFloat, CGFloat, CGFloat)] {
        let a = from * .pi / 180
        sel.move(to: CGPoint(x: x + c * cos(a), y: y + c * sin(a)))
        sel.addArc(center: CGPoint(x: x, y: y), radius: c, startAngle: a, endAngle: a + .pi / 2, clockwise: false)
    }
    let mx = (l + r) / 2, my = (b + t) / 2
    sel.move(to: CGPoint(x: mx - 46, y: t)); sel.addLine(to: CGPoint(x: mx + 46, y: t))
    sel.move(to: CGPoint(x: l, y: my - 46)); sel.addLine(to: CGPoint(x: l, y: my + 46))
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.62))
    ctx.setLineWidth(46)
    ctx.setLineCap(.round)
    ctx.addPath(sel)
    ctx.strokePath()

    // Seçimi çizen imleç
    let tip = CGMutablePath()
    tip.addLines(between: [CGPoint(x: 462, y: 566), CGPoint(x: 802, y: 434), CGPoint(x: 646, y: 382), CGPoint(x: 594, y: 226)])
    tip.closeSubpath()
    let arrow = CGMutablePath()
    arrow.addPath(tip)
    arrow.addPath(tip.copy(strokingWithWidth: 64, lineCap: .round, lineJoin: .round, miterLimit: 1))
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -24 * k), blur: 64 * k, color: CGColor(gray: 0, alpha: 0.7))
    ctx.addPath(arrow)
    ctx.setFillColor(.white)
    ctx.fillPath(using: .winding)
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(arrow)
    ctx.clip(using: .winding)
    gradient(1, 0.82, 590, 200)
    ctx.restoreGState()
    ctx.restoreGState()

    ctx.addPath(rounded(CGRect(x: 103, y: 103, width: 818, height: 818), 183))
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.16))
    ctx.setLineWidth(5)
    ctx.strokePath()
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

for s in [16, 32, 128, 256, 512] {
    try! draw(s).write(to: set.appendingPathComponent("icon_\(s)x\(s).png"))
    try! draw(s * 2).write(to: set.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
let t = Process()
t.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
t.arguments = ["-c", "icns", set.path, "-o", out.appendingPathComponent("AppIcon.icns").path]
try! t.run()
t.waitUntilExit()
exit(t.terminationStatus)
