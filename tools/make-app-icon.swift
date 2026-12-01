// Renders the 1024x1024 app icon:  swift tools/make-app-icon.swift <out.png>
// A tilted page (faint) straightening into a crisp page inside scanner corner brackets.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let out = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"
let s: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(s), height: Int(s), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!

// Background gradient (opaque: iOS masks the corners itself).
let bg = CGGradient(colorsSpace: cs, colors: [
    CGColor(red: 0.22, green: 0.50, blue: 0.95, alpha: 1),
    CGColor(red: 0.10, green: 0.26, blue: 0.66, alpha: 1),
] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])

func page(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

// Ghost of the tilted, skewed photo page.
ctx.saveGState()
ctx.translateBy(x: s / 2, y: s / 2)
ctx.concatenate(CGAffineTransform(a: 1, b: 0.10, c: -0.22, d: 1, tx: 0, ty: 0))
ctx.rotate(by: -0.20)
ctx.addPath(page(CGRect(x: -220, y: -290, width: 440, height: 580), radius: 26))
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
ctx.fillPath()
ctx.restoreGState()

// Crisp, flat page.
let pageRect = CGRect(x: 322, y: 232, width: 380, height: 520)
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: CGColor(red: 0, green: 0.05, blue: 0.2, alpha: 0.45))
ctx.addPath(page(pageRect, radius: 24))
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
ctx.fillPath()
ctx.setShadow(offset: .zero, blur: 0, color: nil)

// Text lines.
ctx.setFillColor(CGColor(red: 0.16, green: 0.40, blue: 0.85, alpha: 1))
ctx.addPath(page(CGRect(x: 372, y: 652, width: 170, height: 34), radius: 17)); ctx.fillPath()
ctx.setFillColor(CGColor(red: 0.78, green: 0.83, blue: 0.92, alpha: 1))
for (i, w) in [280, 250, 280, 210, 260, 180].enumerated() {
    ctx.addPath(page(CGRect(x: 372, y: 586 - CGFloat(i) * 56, width: CGFloat(w), height: 22), radius: 11))
    ctx.fillPath()
}

// Scanner corner brackets.
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
ctx.setLineWidth(30)
ctx.setLineCap(.round); ctx.setLineJoin(.round)
let inset: CGFloat = 196, arm: CGFloat = 120
for (cx, cy, dx, dy) in [(inset, inset, 1.0, 1.0), (s - inset, inset, -1.0, 1.0),
                         (inset, s - inset, 1.0, -1.0), (s - inset, s - inset, -1.0, -1.0)] {
    ctx.move(to: CGPoint(x: cx, y: cy + dy * arm))
    ctx.addLine(to: CGPoint(x: cx, y: cy))
    ctx.addLine(to: CGPoint(x: cx + dx * arm, y: cy))
}
ctx.strokePath()

let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
print("wrote \(out)")
