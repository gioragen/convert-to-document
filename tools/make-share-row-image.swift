// Crops a full-resolution Simulator screenshot of the share sheet (scrolled so the action list shows)
// down to the last three action rows and outlines the "Convert to Document" row.
//
//   swift tools/make-share-row-image.swift <screenshot.png> <out.png> light|dark
//
// Coordinates are for an iPhone 17 Pro screenshot (1206 × 2622 px) with the share sheet scrolled to
// the bottom, as in docs/images/share-sheet-row.jpg. Recapture and adjust if the layout changes.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
let input = URL(fileURLWithPath: args[1]), output = URL(fileURLWithPath: args[2])
let dark = args.count > 3 && args[3] == "dark"

let source = CGImageSourceCreateWithURL(input as CFURL, nil)!
let shot = CGImageSourceCreateImageAtIndex(source, 0, nil)!

// Rows "Print", "Save to Files", "Convert to Document" (top-left origin, px).
let crop = CGRect(x: 48, y: 1845, width: 1110, height: 452)   // the card only; the app rounds its corners
let convertRow = CGRect(x: 48, y: 2146, width: 1110, height: 151)   // card spans x 48…1158

let cropped = shot.cropping(to: crop)!
let w = cropped.width, h = cropped.height
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: w, height: h))

// Highlight in crop space, converted to Core Graphics' bottom-left origin.
var row = convertRow.offsetBy(dx: -crop.minX, dy: -crop.minY).insetBy(dx: 20, dy: 12)
row.origin.y = CGFloat(h) - row.maxY
let accent = dark ? CGColor(red: 0.38, green: 0.60, blue: 1.0, alpha: 1) : CGColor(red: 0.16, green: 0.40, blue: 0.78, alpha: 1)
let path = CGPath(roundedRect: row, cornerWidth: 34, cornerHeight: 34, transform: nil)
ctx.addPath(path)
ctx.setFillColor(accent.copy(alpha: 0.10)!)
ctx.fillPath()
ctx.addPath(path)
ctx.setStrokeColor(accent)
ctx.setLineWidth(7)
ctx.strokePath()

let dest = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
print("wrote \(output.path) (\(w)×\(h))")
