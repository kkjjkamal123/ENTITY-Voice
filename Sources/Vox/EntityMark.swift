import AppKit
import SwiftUI

/// The ENTITY Voice mark: the ENTITY pixel "E" inside a pixel microphone (capsule, cradle and stand).
/// `#` is drawn; `+` is the inside of the capsule, filled only in the "active" variant (the E then shows as a
/// cut-out). Icon/make-icon.swift draws the app icon from the same grid.
enum EntityMark {
    static let rows: [String] = [
        "............###########............",
        "..........###############..........",
        ".........###+++++++++++###.........",
        "........###+++++++++++++###........",
        ".......###+++++++++++++++###.......",
        ".......##+++############++##.......",
        "......##++###++++++++++#+++##......",
        "......##++#+++##########+++##......",
        "......##++#+++##########+++##......",
        "......##++#+#####++++++++++##......",
        "......##++#+####+++++++++++##......",
        "......##++#+##+++++++++++++##......",
        "......##++#+##+++++++++++++##......",
        "......##++#++###########+++##......",
        "......##++#++++++++++++#+++##......",
        "......##++#++###########+++##......",
        ".##...##++#+##+++++++++++++##...##.",
        ".##...##++#+##+++++++++++++##...##.",
        ".##...##++#+####+++++++++++##...##.",
        ".##...##++#+#####++++++++++##...##.",
        ".##...##++#+++##########+++##...##.",
        ".###..##++#+++##########+++##..###.",
        "..##..##++###++++++++++#+++##..##..",
        "..###..##+++############++##..###..",
        "...##..###+++++++++++++++###..##...",
        "...###..###+++++++++++++###..###...",
        "....###..###+++++++++++###..###....",
        ".....###..###############..###.....",
        "......###...###########...###......",
        ".......####.............####.......",
        ".........#####.......#####.........",
        "...........#############...........",
        ".............#########.............",
        "................###................",
        "................###................",
        "................###................",
        "..........###############..........",
        "..........###############..........",
    ]
    static let size = CGSize(width: rows[0].count, height: rows.count)

    /// The mark's cells scaled to fit `rect` (centered, square cells), y pointing down.
    static func path(in rect: CGRect, active: Bool = false) -> CGPath {
        let cell = min(rect.width / size.width, rect.height / size.height)
        let x0 = rect.midX - size.width * cell / 2, y0 = rect.midY - size.height * cell / 2
        let p = CGMutablePath()
        for (y, row) in rows.enumerated() {
            // One rectangle per horizontal run keeps the path small and seam-free.
            var start: Int?
            for (x, c) in Array(row + ".").enumerated() {
                // Active: the capsule is filled and the E is cut out of it.
                let on = c == "#" ? !(active && insideCapsule(x: x, y: y)) : active && c == "+"
                if on, start == nil { start = x }
                if !on, let s = start {
                    p.addRect(CGRect(x: x0 + CGFloat(s) * cell, y: y0 + CGFloat(y) * cell, width: CGFloat(x - s) * cell, height: cell))
                    start = nil
                }
            }
        }
        return p
    }

    /// Whether a cell lies between `+` cells on its row, i.e. belongs to the E rather than the frame.
    static func insideCapsule(x: Int, y: Int) -> Bool {
        let row = Array(rows[y])
        return row[..<x].contains("+") && row[(x + 1)...].contains("+")
    }

    /// Menu bar glyph: a template image, so macOS tints it for light, dark and highlighted menu bars.
    static func menuBarImage(active: Bool) -> NSImage {
        let h = size.height / 2, w = size.width / 2     // half-point cells: one pixel each on Retina, so edges stay crisp
        let img = NSImage(size: NSSize(width: w, height: h), flipped: true) { r in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.addPath(path(in: r, active: active))
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "ENTITY Voice"
        return img
    }
}

/// The mark as a SwiftUI shape (fill it with any style).
struct EntityMarkShape: Shape {
    var active = false
    func path(in rect: CGRect) -> Path { Path(EntityMark.path(in: rect, active: active)) }
}
