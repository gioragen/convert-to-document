import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ConvertToDocument

// MARK: - Corner mapping math

@Suite("Corner mapping")
struct CornerMappingTests {
    /// A normalized, lower-left-origin quad as Vision reports it: page tilted, top edge high in the frame.
    let visionQuad = DocumentQuad(
        topLeft: CGPoint(x: 0.10, y: 0.90),
        topRight: CGPoint(x: 0.80, y: 0.95),
        bottomRight: CGPoint(x: 0.90, y: 0.20),
        bottomLeft: CGPoint(x: 0.15, y: 0.10)
    )

    @Test("Vision → Core Image scales without flipping y (both are lower-left origin)")
    func coreImageNoFlip() {
        let q = visionQuad.inCoreImageSpace(extent: CGRect(x: 0, y: 0, width: 1000, height: 2000))
        #expect(q.topLeft == CGPoint(x: 100, y: 1800))
        #expect(q.topRight == CGPoint(x: 800, y: 1900))
        #expect(q.bottomRight == CGPoint(x: 900, y: 400))
        #expect(q.bottomLeft == CGPoint(x: 150, y: 200))
        // The visual top edge stays above the bottom edge in a y-up space.
        #expect(q.topLeft.y > q.bottomLeft.y)
    }

    @Test("Vision → Core Image honours a non-zero extent origin")
    func coreImageExtentOffset() {
        let q = visionQuad.inCoreImageSpace(extent: CGRect(x: -50, y: 30, width: 1000, height: 2000))
        #expect(q.topLeft == CGPoint(x: 50, y: 1830))
        #expect(q.bottomLeft == CGPoint(x: 100, y: 230))
    }

    @Test("Vision → SwiftUI flips y (top-left origin)")
    func topLeftFlips() {
        let q = visionQuad.inTopLeftSpace(size: CGSize(width: 300, height: 400))
        #expect(isClose(q.topLeft, CGPoint(x: 30, y: 40)))
        #expect(isClose(q.topRight, CGPoint(x: 240, y: 20)))
        #expect(isClose(q.bottomRight, CGPoint(x: 270, y: 320)))
        #expect(isClose(q.bottomLeft, CGPoint(x: 45, y: 360)))
        // In a y-down space the visual top edge has the smaller y.
        #expect(q.topLeft.y < q.bottomLeft.y)
    }

    @Test("The two pixel spaces agree: y_topLeft == height − y_coreImage")
    func spacesAgree() {
        let size = CGSize(width: 640, height: 480)
        let ci = visionQuad.inCoreImageSpace(extent: CGRect(origin: .zero, size: size))
        let ui = visionQuad.inTopLeftSpace(size: size)
        for (a, b) in zip(ci.corners, ui.corners) {
            #expect(abs(a.x - b.x) < 1e-9)
            #expect(abs(a.y - (size.height - b.y)) < 1e-9)
        }
    }

    @Test("Corners of the unit square map to the image corners")
    func unitSquare() {
        let unit = DocumentQuad(topLeft: CGPoint(x: 0, y: 1), topRight: CGPoint(x: 1, y: 1),
                                bottomRight: CGPoint(x: 1, y: 0), bottomLeft: CGPoint(x: 0, y: 0))
        let extent = CGRect(x: 0, y: 0, width: 4032, height: 3024)
        let q = unit.inCoreImageSpace(extent: extent)
        #expect(q.topLeft == CGPoint(x: 0, y: 3024))
        #expect(q.bottomRight == CGPoint(x: 4032, y: 0))
        #expect(unit.area == 1)
    }
}

// MARK: - Quad validity

@Suite("Quad validity")
struct QuadValidityTests {
    @Test func convexQuadIsPlausible() {
        let q = DocumentQuad(topLeft: CGPoint(x: 0.2, y: 0.8), topRight: CGPoint(x: 0.8, y: 0.85),
                             bottomRight: CGPoint(x: 0.85, y: 0.2), bottomLeft: CGPoint(x: 0.15, y: 0.15))
        #expect(q.isConvex)
        #expect(q.isPlausibleNormalized())
    }

    @Test func bowTieIsRejected() {
        // topRight and bottomRight swapped -> self-intersecting.
        let q = DocumentQuad(topLeft: CGPoint(x: 0.2, y: 0.8), topRight: CGPoint(x: 0.8, y: 0.2),
                             bottomRight: CGPoint(x: 0.8, y: 0.8), bottomLeft: CGPoint(x: 0.2, y: 0.2))
        #expect(!q.isConvex)
        #expect(!q.isPlausibleNormalized())
    }

    @Test func tinyQuadIsRejected() {
        let q = DocumentQuad(topLeft: CGPoint(x: 0.5, y: 0.55), topRight: CGPoint(x: 0.55, y: 0.55),
                             bottomRight: CGPoint(x: 0.55, y: 0.5), bottomLeft: CGPoint(x: 0.5, y: 0.5))
        #expect(q.isConvex)
        #expect(abs(q.area - 0.0025) < 1e-9)
        #expect(!q.isPlausibleNormalized())
    }

    @Test func degenerateQuadIsNotConvex() {
        let p = CGPoint(x: 0.5, y: 0.5)
        #expect(!DocumentQuad(topLeft: p, topRight: p, bottomRight: p, bottomLeft: p).isConvex)
    }
}

// MARK: - Loading

@Suite("Loading")
struct LoadingTests {
    @Test("EXIF orientation is applied: landscape pixels tagged 6 load as portrait")
    func appliesOrientation() throws {
        let data = try jpeg(solidImage(width: 400, height: 300), orientation: 6)
        let image = try DocumentRectifier(maxPixelSize: 4096).loadUpright(imageData: data)
        #expect(image.width == 300)
        #expect(image.height == 400)
    }

    @Test("Large images are downsampled to maxPixelSize on the long side")
    func downsamples() throws {
        let data = try jpeg(solidImage(width: 2000, height: 1000), orientation: 1)
        let image = try DocumentRectifier(maxPixelSize: 512).loadUpright(imageData: data)
        #expect(max(image.width, image.height) == 512)
        #expect(image.width == 512)
    }

    @Test("Small images are not upscaled")
    func noUpscale() throws {
        let data = try jpeg(solidImage(width: 200, height: 100), orientation: 1)
        let image = try DocumentRectifier(maxPixelSize: 4096).loadUpright(imageData: data)
        #expect(image.width == 200)
        #expect(image.height == 100)
    }

    @Test func rejectsNonImageData() {
        #expect(throws: DocumentRectifierError.self) {
            try DocumentRectifier().loadUpright(imageData: Data("not an image".utf8))
        }
    }
}

// MARK: - End to end

/// Runs the real Vision request. On device / macOS that is document segmentation; in the Simulator it is
/// rectangle detection, because the segmentation model is non-functional there (see `detectDocument(in:)`).
@Suite("End to end")
struct EndToEndTests {
    @Test("A page warped into a photo is found, and its corners come back where we put them")
    func detectsAndRectifiesSyntheticPage() async throws {
        let size = CGSize(width: 1200, height: 1600)
        // Where the page goes, in Core Image (lower-left) pixels.
        let placed = DocumentQuad(topLeft: CGPoint(x: 220, y: 1380), topRight: CGPoint(x: 1000, y: 1430),
                                  bottomRight: CGPoint(x: 1060, y: 260), bottomLeft: CGPoint(x: 160, y: 200))
        let photo = try syntheticPhoto(size: size, page: placed)

        let result = try await DocumentRectifier().process(uprightImage: photo)
        let quad = try #require(result.quad, "Vision did not find the page")

        // Detected corners (normalized) mapped back to pixels should land near where the page was placed.
        let found = quad.inCoreImageSpace(extent: CGRect(origin: .zero, size: size))
        for (f, p) in zip(found.corners, placed.corners) {
            #expect(hypot(f.x - p.x, f.y - p.y) < 40, "corner \(f) too far from \(p)")
        }
        // The output is the flattened page: portrait, roughly the page's proportions.
        #expect(result.output.height > result.output.width)
        let jpeg = try DocumentRectifier().jpegData(from: result.output)
        #expect(jpeg.starts(with: [0xFF, 0xD8]))
    }

    @Test("A photo with no page is passed through unchanged")
    func noDocumentPassesThrough() async throws {
        let blank = try solidImage(width: 800, height: 600, gray: 0.45)
        let result = try await DocumentRectifier().process(uprightImage: blank)
        #expect(result.quad == nil)
        #expect(result.output === blank)
    }
}

// MARK: - Intent helpers

@Suite("Intent")
struct IntentTests {
    @Test func outputFileName() {
        #expect(RectifyDocumentIntent.outputName(
            for: .init(data: Data(), filename: "IMG_1234.HEIC"), index: 0) == "IMG_1234 (Document).jpg")
        #expect(RectifyDocumentIntent.outputName(
            for: .init(data: Data(), filename: ""), index: 2) == "Document 3.jpg")
    }
}

// MARK: - Fixtures

private func isClose(_ a: CGPoint, _ b: CGPoint, tolerance: CGFloat = 1e-9) -> Bool {
    abs(a.x - b.x) < tolerance && abs(a.y - b.y) < tolerance
}

private struct FixtureError: Error {}

private func solidImage(width: Int, height: Int, gray: CGFloat = 0.5) throws -> CGImage {
    guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw FixtureError() }
    ctx.setFillColor(CGColor(red: gray, green: gray, blue: gray, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let image = ctx.makeImage() else { throw FixtureError() }
    return image
}

private func jpeg(_ image: CGImage, orientation: Int) throws -> Data {
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw FixtureError() }
    CGImageDestinationAddImage(dest, image, [
        kCGImagePropertyOrientation: NSNumber(value: orientation),
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFOrientation: NSNumber(value: orientation)],
    ] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw FixtureError() }
    return data as Data
}

/// A white "page" with dark text-like bars, perspective-warped onto a dark, slightly noisy desk.
private func syntheticPhoto(size: CGSize, page: DocumentQuad) throws -> CGImage {
    let pageSize = CGSize(width: 850, height: 1100)
    guard let pctx = CGContext(data: nil, width: Int(pageSize.width), height: Int(pageSize.height),
                               bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw FixtureError() }
    pctx.setFillColor(CGColor(red: 0.98, green: 0.98, blue: 0.96, alpha: 1))
    pctx.fill(CGRect(origin: .zero, size: pageSize))
    pctx.setFillColor(CGColor(red: 0.15, green: 0.15, blue: 0.18, alpha: 1))
    pctx.fill(CGRect(x: 80, y: 960, width: 420, height: 50))
    for i in 0..<16 {
        let width = CGFloat([620, 560, 680, 500][i % 4])
        pctx.fill(CGRect(x: 80, y: 880 - CGFloat(i) * 48, width: width, height: 18))
    }
    guard let pageImage = pctx.makeImage() else { throw FixtureError() }

    let warp = CIFilter.perspectiveTransform()
    warp.inputImage = CIImage(cgImage: pageImage)
    warp.topLeft = page.topLeft
    warp.topRight = page.topRight
    warp.bottomRight = page.bottomRight
    warp.bottomLeft = page.bottomLeft

    let rect = CGRect(origin: .zero, size: size)
    let desk = CIImage(color: CIColor(red: 0.25, green: 0.18, blue: 0.12)).cropped(to: rect)
    let noise = CIFilter.randomGenerator().outputImage!
        .applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.06, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0.06, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0.06, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
        .cropped(to: rect)
    let background = noise.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: desk])
    let composed = try #require(warp.outputImage).composited(over: background).cropped(to: rect)
    guard let cg = CIContext().createCGImage(composed, from: rect) else { throw FixtureError() }
    return cg
}
