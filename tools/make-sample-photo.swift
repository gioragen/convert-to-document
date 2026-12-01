// Generates a synthetic "photo of a document" for testing Rectify Document.
//
//   swift tools/make-sample-photo.swift docs/images/sample-photo.jpg
//
// The page is rendered flat, warped into perspective on a wood-like desk, given a soft shadow and
// uneven lighting, then saved the way an iPhone saves a portrait photo: the pixel buffer is stored
// rotated (landscape) with EXIF Orientation = 6 ("right"). A loader that ignores EXIF orientation
// will see the page sideways, so this also exercises the orientation handling.
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import ImageIO
import UniformTypeIdentifiers

let outPath = CommandLine.arguments.dropFirst().first ?? "sample-photo.jpg"
let ctx = CIContext()
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

// MARK: Flat page (US Letter at 200 dpi)

let pageSize = CGSize(width: 1700, height: 2200)

func renderPage() -> CGImage {
    let cg = CGContext(data: nil, width: Int(pageSize.width), height: Int(pageSize.height), bitsPerComponent: 8,
                       bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    cg.setFillColor(CGColor(red: 0.97, green: 0.96, blue: 0.93, alpha: 1))
    cg.fill(CGRect(origin: .zero, size: pageSize))

    // Flip to top-left so text layout reads naturally.
    cg.translateBy(x: 0, y: pageSize.height)
    cg.scaleBy(x: 1, y: -1)

    func text(_ s: String, at p: CGPoint, size: CGFloat, weight: NSFont.Weight = .regular,
              color: NSColor = NSColor(white: 0.12, alpha: 1)) {
        let attr = NSAttributedString(string: s, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color,
        ])
        let line = CTLineCreateWithAttributedString(attr)
        cg.saveGState()
        cg.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        cg.textPosition = CGPoint(x: p.x, y: p.y + size)
        CTLineDraw(line, cg)
        cg.restoreGState()
    }

    let accent = NSColor(red: 0.13, green: 0.32, blue: 0.62, alpha: 1)
    cg.setFillColor(accent.cgColor)
    cg.fill(CGRect(x: 140, y: 140, width: 90, height: 90))
    text("Northwind Supply Co.", at: CGPoint(x: 260, y: 150), size: 54, weight: .semibold)
    text("42 Harbor Lane · Springfield", at: CGPoint(x: 260, y: 220), size: 30, color: .darkGray)
    text("INVOICE", at: CGPoint(x: 1180, y: 150), size: 72, weight: .bold, color: accent)
    text("No. 2026-0418", at: CGPoint(x: 1190, y: 245), size: 30, color: .darkGray)

    text("Bill to", at: CGPoint(x: 140, y: 400), size: 30, weight: .semibold, color: .darkGray)
    text("Example Studio", at: CGPoint(x: 140, y: 445), size: 38)
    text("7 Market Street, Suite 3", at: CGPoint(x: 140, y: 495), size: 34)
    text("Date: 18 April 2026", at: CGPoint(x: 1100, y: 445), size: 34)
    text("Due: 18 May 2026", at: CGPoint(x: 1100, y: 495), size: 34)

    // Table
    let rows: [(String, String, String)] = [
        ("Description", "Qty", "Amount"),
        ("Recycled paper, A4, 5 reams", "5", "$42.50"),
        ("Archival folders, blue", "20", "$31.00"),
        ("Label printer tape, 12 mm", "4", "$27.96"),
        ("Desk lamp, warm LED", "1", "$58.00"),
        ("Shipping and handling", "1", "$12.00"),
    ]
    var y: CGFloat = 640
    for (i, r) in rows.enumerated() {
        if i == 0 {
            cg.setFillColor(accent.withAlphaComponent(0.12).cgColor)
            cg.fill(CGRect(x: 140, y: y - 20, width: 1420, height: 80))
        }
        let w: NSFont.Weight = i == 0 ? .semibold : .regular
        text(r.0, at: CGPoint(x: 170, y: y), size: 38, weight: w)
        text(r.1, at: CGPoint(x: 1030, y: y), size: 38, weight: w)
        text(r.2, at: CGPoint(x: 1300, y: y), size: 38, weight: w)
        y += 110
        cg.setFillColor(NSColor(white: 0.75, alpha: 1).cgColor)
        cg.fill(CGRect(x: 140, y: y - 30, width: 1420, height: 2))
    }
    text("Total", at: CGPoint(x: 1030, y: y + 20), size: 44, weight: .bold)
    text("$171.46", at: CGPoint(x: 1280, y: y + 20), size: 44, weight: .bold, color: accent)

    let notes = [
        "Thank you for your order. Payment is due within 30 days of the invoice date.",
        "Please include the invoice number with your payment. Questions about this",
        "invoice can be sent to the accounts team at the address above.",
    ]
    for (i, n) in notes.enumerated() {
        text(n, at: CGPoint(x: 140, y: 1700 + CGFloat(i) * 56), size: 34, color: NSColor(white: 0.3, alpha: 1))
    }
    return cg.makeImage()!
}

// MARK: Desk background (portrait 3024 x 4032, like a 12 MP iPhone photo)

let photoSize = CGSize(width: 3024, height: 4032)
let photoRect = CGRect(origin: .zero, size: photoSize)

func desk() -> CIImage {
    // Wood grain: stretched noise, tinted brown.
    let noise = CIFilter.randomGenerator().outputImage!
        .transformed(by: CGAffineTransform(scaleX: 1.5, y: 90))
        .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 2])
    let grain = noise.applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: 0.12, y: 0, z: 0, w: 0),
        "inputGVector": CIVector(x: 0, y: 0.08, z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: 0.05, w: 0),
        "inputBiasVector": CIVector(x: 0.43, y: 0.29, z: 0.18, w: 1),
    ])
    let fine = CIFilter.randomGenerator().outputImage!
        .applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.04, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0.04, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0.04, w: 0),
            "inputBiasVector": CIVector(x: -0.02, y: -0.02, z: -0.02, w: 0),
        ])
    return fine.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: grain])
        .cropped(to: photoRect)
}

// MARK: Compose

let page = CIImage(cgImage: renderPage())
// Page corners in the photo (Core Image space: origin lower-left). Tilted and foreshortened.
let tl = CGPoint(x: 520, y: 3420), tr = CGPoint(x: 2470, y: 3560)
let br = CGPoint(x: 2700, y: 760), bl = CGPoint(x: 360, y: 900)

let warp = CIFilter.perspectiveTransform()
warp.inputImage = page
warp.topLeft = tl; warp.topRight = tr; warp.bottomRight = br; warp.bottomLeft = bl
let warpedPage = warp.outputImage!

// Soft shadow: the page's alpha, darkened, blurred, offset.
let shadow = warpedPage
    .applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.55),
    ])
    .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 30])
    .transformed(by: CGAffineTransform(translationX: 25, y: -35))

var photo = warpedPage.composited(over: shadow.composited(over: desk()))

// Uneven lighting: bright upper-left, dimmer lower-right.
let light = CIFilter.radialGradient()
light.center = CGPoint(x: 900, y: 3300)
light.radius0 = 300
light.radius1 = 3800
light.color0 = CIColor(red: 1.05, green: 1.03, blue: 1.0)
light.color1 = CIColor(red: 0.55, green: 0.52, blue: 0.5)
photo = photo.applyingFilter("CIMultiplyCompositing",
                             parameters: [kCIInputBackgroundImageKey: light.outputImage!.cropped(to: photoRect)])
// Slight camera softness.
photo = photo.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.2]).cropped(to: photoRect)

// MARK: Save like an iPhone: landscape pixels + EXIF orientation 6

// Orientation 6 means "rotate 90° clockwise to display". Store pixels rotated 90° counter-clockwise.
let stored = photo.oriented(.left)
let storedTranslated = stored.transformed(by: CGAffineTransform(translationX: -stored.extent.minX, y: -stored.extent.minY))
let cgOut = ctx.createCGImage(storedTranslated, from: storedTranslated.extent, format: .RGBA8, colorSpace: sRGB)!

let url = URL(fileURLWithPath: outPath)
let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, cgOut, [
    kCGImagePropertyOrientation: NSNumber(value: 6),
    kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFOrientation: NSNumber(value: 6)],
    kCGImageDestinationLossyCompressionQuality: NSNumber(value: 0.85),
] as CFDictionary)
CGImageDestinationFinalize(dest)
print("wrote \(outPath) (stored \(cgOut.width)x\(cgOut.height), EXIF orientation 6)")
