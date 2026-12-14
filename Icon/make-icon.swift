// Draws the ENTITY Voice app icon and writes Icon/AppIcon.icns.  Run: swift Icon/make-icon.swift
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// The mark's grid, read from the app's source so the icon and the in-app mark never drift apart.
let markRows: [String] = {
    let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Sources/Vox/EntityMark.swift")
    let text = try! String(contentsOf: src, encoding: .utf8)
    return text.matches(of: #/"([.\#+]+)",/#).map { String($0.1) }
}()

func draw(_ ctx: CGContext, _ s: CGFloat) {
    let u = s / 1024
    let space = CGColorSpace(name: CGColorSpace.displayP3)!
    func c(_ w: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: [w, w, w, a])! }

    // macOS icon grid: 824pt body, continuous-corner squircle.
    let body = CGRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
    let shape = CGPath(roundedRect: body, cornerWidth: 186 * u, cornerHeight: 186 * u, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12 * u), blur: 28 * u, color: c(0, 0.4))
    ctx.addPath(shape); ctx.setFillColor(c(0)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    // ENTITY black, lit softly from above.
    let bg = CGGradient(colorsSpace: space, colors: [c(0.13), c(0.02)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
    let halo = CGGradient(colorsSpace: space, colors: [c(1, 0.10), c(1, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(halo, startCenter: CGPoint(x: 512 * u, y: 540 * u), startRadius: 0,
                           endCenter: CGPoint(x: 512 * u, y: 540 * u), endRadius: 360 * u, options: [])

    // The pixel mark, white, on whole pixels where the size allows.
    let cols = CGFloat(markRows[0].count), rowsN = CGFloat(markRows.count)
    var cell = 560 * u / rowsN
    if cell >= 2 { cell = cell.rounded(.down) }
    let x0 = (512 * u - cols * cell / 2).rounded(), y0 = (512 * u + rowsN * cell / 2).rounded()
    ctx.setShadow(offset: .zero, blur: 24 * u, color: c(1, 0.35))
    ctx.setFillColor(c(1))
    for (y, row) in markRows.enumerated() {
        for (x, ch) in row.enumerated() where ch == "#" {
            ctx.addRect(CGRect(x: x0 + CGFloat(x) * cell, y: y0 - CGFloat(y + 1) * cell, width: cell, height: cell))
        }
    }
    ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)

    // Glass: top sheen.
    let sheen = CGGradient(colorsSpace: space, colors: [c(1, 0.10), c(1, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.midY + 120 * u), options: [])
    ctx.restoreGState()

    ctx.addPath(shape)
    ctx.setStrokeColor(c(1, 0.16)); ctx.setLineWidth(3 * u); ctx.strokePath()
}

let dir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Icon")
let iconset = dir.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .high
        draw(ctx, CGFloat(px))
        let name = "icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"
        let dest = CGImageDestinationCreateWithURL(iconset.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(dest)
    }
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", dir.appendingPathComponent("AppIcon.icns").path]
try! p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
print("wrote \(dir.appendingPathComponent("AppIcon.icns").path)")
