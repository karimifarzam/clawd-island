// Draws the iOS app icon: an opaque, full-bleed 1024px square (iOS rounds the corners itself).
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let side = 1024
let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let s = CGFloat(side)
let gradient = CGGradient(colorsSpace: nil, colors: [CGColor(gray: 0.13, alpha: 1), CGColor(gray: 0, alpha: 1)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: s), end: CGPoint(x: 0, y: 0), options: [])
let px: CGFloat = 40
let ox = s / 2 - px * 8, top = s / 2 + px * 6   // sprite rows count down from `top`
func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: CGColor) {
    ctx.setFillColor(c)
    ctx.fill(CGRect(x: ox + CGFloat(x) * px, y: top - CGFloat(y + h) * px, width: CGFloat(w) * px, height: CGFloat(h) * px))
}
let orange = CGColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 1)
let eye = CGColor(gray: 0.04, alpha: 1)
fill(2, 2, 12, 8, orange); fill(0, 6, 2, 2, orange); fill(14, 6, 2, 2, orange)
for x in [3, 5, 10, 12] { fill(x, 10, 1, 2, orange) }
for x in [4, 11] { fill(x, 4, 1, 2, eye) }
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
