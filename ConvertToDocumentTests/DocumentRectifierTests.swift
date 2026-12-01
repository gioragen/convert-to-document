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
        let image = try DocumentRectifier().loadUpright(imageData: data)
        #expect(image.width == 300)
        #expect(image.height == 400)
    }

    @Test("Large images are halved until they fit maxPixelSize")
    func downsamples() throws {
        let data = try jpeg(solidImage(width: 2000, height: 1000), orientation: 1)
        let image = try DocumentRectifier(maxPixelSize: 512).loadUpright(imageData: data)
        #expect(image.width == 500)    // 2000 → 1000 → 500
        #expect(image.height == 250)
    }

    @Test("Decode size is the long edge halved until it fits (cheap for JPEG/HEIC decoders)",
          arguments: [(4032, 2016), (5712, 2856), (8064, 2016), (2556, 2556), (3000, 3000), (6000, 3000), (0, 1)])
    func decodeLongEdge(source: Int, expected: Int) {
        #expect(DocumentRectifier.decodeLongEdge(sourceLongEdge: source, maxPixelSize: 3000) == expected)
    }

    @Test("Small images are not upscaled")
    func noUpscale() throws {
        let data = try jpeg(solidImage(width: 200, height: 100), orientation: 1)
        let image = try DocumentRectifier().loadUpright(imageData: data)
        #expect(image.width == 200)
        #expect(image.height == 100)
    }

    @Test("Subsample factor is the smallest power of two that fits",
          arguments: [(4032, 2), (5712, 2), (8064, 4), (3000, 1), (2556, 1), (6001, 4)])
    func subsampleFactor(source: Int, expected: Int) {
        #expect(DocumentRectifier.subsampleFactor(sourceLongEdge: source, maxPixelSize: 3000) == expected)
    }

    @Test("Low memory headroom lowers the page size limit",
          arguments: [(0, 3000), (200, 3000), (80, 3000), (79, 2048), (45, 2048), (44, 1500), (10, 1500)])
    func memoryPolicy(availableMB: Int, expected: Int) {
        #expect(DocumentRectifier.maxPixelSize(availableMemory: availableMB * 1_048_576) == expected)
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

    @Test("The share-extension path whitens grey paper (CIDocumentEnhancer at full precision)")
    func pagePathWhitensPaper() async throws {
        let size = CGSize(width: 1200, height: 1600)
        let placed = DocumentQuad(topLeft: CGPoint(x: 220, y: 1380), topRight: CGPoint(x: 1000, y: 1430),
                                  bottomRight: CGPoint(x: 1060, y: 260), bottomLeft: CGPoint(x: 160, y: 200))
        let photo = try syntheticPhoto(size: size, page: placed, paper: 0.72)   // grey, like paper in dim light
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("photo.jpg")
        try DocumentRectifier().jpegData(from: photo).write(to: file)

        let page = try await DocumentRectifier(maxPixelSize: 3000).processPage(fileURL: file)
        #expect(page.detectedDocument)
        let source = try #require(CGImageSourceCreateWithData(page.jpeg as CFData, nil))
        let output = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        // Input paper is 0.72 × 255 ≈ 184. The enhancer should push it close to white.
        #expect(try paperBrightness(output) > 235)
    }

    @Test("Page path: a sideways-stored photo (EXIF 6) is detected in the upright frame and comes out upright")
    func pagePathHonoursOrientation() async throws {
        let size = CGSize(width: 1200, height: 1600)
        let placed = DocumentQuad(topLeft: CGPoint(x: 220, y: 1380), topRight: CGPoint(x: 1000, y: 1430),
                                  bottomRight: CGPoint(x: 1060, y: 260), bottomLeft: CGPoint(x: 160, y: 200))
        let upright = try syntheticPhoto(size: size, page: placed)
        let reference = try await DocumentRectifier().process(uprightImage: upright)
        try #require(reference.detectedDocument)

        // Store it like an iPhone does: pixels rotated to landscape, EXIF orientation 6.
        let stored = CIImage(cgImage: upright).oriented(.left)
        let storedImage = try #require(CIContext().createCGImage(stored, from: stored.extent))
        #expect(storedImage.width == 1600 && storedImage.height == 1200)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("sideways.jpg")
        try jpeg(storedImage, orientation: 6).write(to: file)

        let page = try await DocumentRectifier().processPage(fileURL: file)
        #expect(page.detectedDocument)
        let source = try #require(CGImageSourceCreateWithData(page.jpeg as CFData, nil))
        let output = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        // Same page as the upright reference: portrait, same proportions (±3%).
        #expect(output.height > output.width)
        let aspect = Double(output.width) / Double(output.height)
        let expected = Double(reference.output.width) / Double(reference.output.height)
        #expect(abs(aspect - expected) / expected < 0.03, "aspect \(aspect) vs \(expected)")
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

/// Mean brightness (0–255) of the image's top band, which is blank paper in the synthetic page.
private func paperBrightness(_ image: CGImage) throws -> Double {
    let ci = CIImage(cgImage: image)
    let e = ci.extent
    let band = CGRect(x: e.minX + e.width * 0.1, y: e.maxY - e.height * 0.08, width: e.width * 0.8, height: e.height * 0.05)
    let average = ci.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: band)])
    var px = [UInt8](repeating: 0, count: 4)
    CIContext().render(average, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    return (Double(px[0]) + Double(px[1]) + Double(px[2])) / 3
}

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
private func syntheticPhoto(size: CGSize, page: DocumentQuad, paper: CGFloat = 0.98) throws -> CGImage {
    let pageSize = CGSize(width: 850, height: 1100)
    guard let pctx = CGContext(data: nil, width: Int(pageSize.width), height: Int(pageSize.height),
                               bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw FixtureError() }
    pctx.setFillColor(CGColor(red: paper, green: paper, blue: paper * 0.98, alpha: 1))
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
