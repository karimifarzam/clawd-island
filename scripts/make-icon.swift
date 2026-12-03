// Draws the app icon (Clawd on a black tile) and writes an .iconset folder.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ side: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(side)
    let tile = CGRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let shape = NSBezierPath(roundedRect: tile, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(starting: NSColor(white: 0.13, alpha: 1), ending: .black)!.draw(in: shape, angle: -90)

    // 16×12 sprite, drawn with y pointing down from the top of its box.
    let px = (tile.width * 0.66 / 16).rounded(.down)
    let ox = tile.midX - px * 8
    let top = tile.midY + px * 5 + px  // sprite's visible rows are 2…11
    func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: NSColor) {
        color.setFill()
        CGRect(x: ox + CGFloat(x) * px, y: top - CGFloat(y + h) * px, width: CGFloat(w) * px, height: CGFloat(h) * px).fill()
    }
    let orange = NSColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 1)
    fill(2, 2, 12, 8, orange)
    fill(0, 6, 2, 2, orange)
    fill(14, 6, 2, 2, orange)
    for x in [3, 5, 10, 12] { fill(x, 10, 1, 2, orange) }
    for x in [4, 11] { fill(x, 4, 1, 2, NSColor(white: 0.04, alpha: 1)) }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    try! render(points * scale).write(to: out.appendingPathComponent(name))
}
