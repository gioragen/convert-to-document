import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

// Core processing for "Rectify Document": find the page in a photo, flatten it, clean it up.
//
// Pipeline:
//   1. Load with ImageIO, applying the EXIF orientation and downsampling in one step
//      (CGImageSourceCreateThumbnailAtIndex with kCGImageSourceCreateThumbnailWithTransform).
//      After this the pixels are upright, so Vision and Core Image see the same image.
//   2. Vision document segmentation -> four corners, normalized 0...1, lower-left origin.
//   3. Map corners into Core Image pixel space (also lower-left origin) -> CIPerspectiveCorrection.
//   4. CIDocumentEnhancer (shadow removal, whiter paper, more contrast) -> JPEG.
//
// No UIKit here on purpose: the file builds for iOS and macOS, which keeps it testable anywhere.

// MARK: - Quad geometry

/// The four corners of a page.
///
/// Coordinate conventions matter here, and they are the classic source of bugs in this pipeline:
/// - **Vision** reports points normalized to 0...1 with the origin at the **lower-left**.
/// - **Core Image** works in pixels, also with the origin at the **lower-left**. So going from Vision to
///   Core Image is a scale (and an offset by the image extent's origin), with **no y-flip**.
/// - **UIKit / SwiftUI** draw with the origin at the **top-left**. Only that mapping flips y.
///
/// "Top" and "bottom" in the corner names always mean the page as the viewer sees it, whatever the space.
struct DocumentQuad: Equatable, Sendable {
    var topLeft: CGPoint
    var topRight: CGPoint
    var bottomRight: CGPoint
    var bottomLeft: CGPoint

    /// Corners in drawing order around the page (clockwise as seen on screen).
    var corners: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

    /// Maps a normalized, lower-left-origin quad (Vision) into Core Image pixel space for an image with `extent`.
    /// Both spaces are lower-left origin, so y is scaled, not flipped.
    func inCoreImageSpace(extent: CGRect) -> DocumentQuad {
        func map(_ p: CGPoint) -> CGPoint {
            CGPoint(x: extent.minX + p.x * extent.width,
                    y: extent.minY + p.y * extent.height)
        }
        return DocumentQuad(topLeft: map(topLeft), topRight: map(topRight),
                            bottomRight: map(bottomRight), bottomLeft: map(bottomLeft))
    }

    /// Maps a normalized, lower-left-origin quad (Vision) into top-left-origin points for a view of `size`
    /// (UIKit / SwiftUI). This is the one mapping that flips y.
    func inTopLeftSpace(size: CGSize) -> DocumentQuad {
        func map(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height)
        }
        return DocumentQuad(topLeft: map(topLeft), topRight: map(topRight),
                            bottomRight: map(bottomRight), bottomLeft: map(bottomLeft))
    }

    /// Area enclosed by the quad (shoelace formula), in the quad's own units.
    var area: CGFloat {
        let pts = corners
        var sum: CGFloat = 0
        for i in pts.indices {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }

    /// True when the four corners form a convex quadrilateral (no bow-tie / self-intersection).
    var isConvex: Bool {
        let pts = corners
        var sign: CGFloat = 0
        for i in pts.indices {
            let a = pts[i], b = pts[(i + 1) % 4], c = pts[(i + 2) % 4]
            let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
            if cross == 0 { continue }
            if sign == 0 { sign = cross } else if (cross > 0) != (sign > 0) { return false }
        }
        return sign != 0
    }

    /// Whether a normalized quad is worth correcting: convex and covering a sensible part of the frame.
    /// Rejects degenerate detections that would produce a sliver or a mirrored mess.
    func isPlausibleNormalized(minimumArea: CGFloat = 0.04) -> Bool {
        isConvex && area >= minimumArea
    }
}

// MARK: - Results and errors

struct RectificationResult: @unchecked Sendable {
    /// The upright, downsampled input that Vision and Core Image worked on.
    let source: CGImage
    /// Detected page corners, normalized, lower-left origin. `nil` when no page was found.
    let quad: DocumentQuad?
    /// Detection confidence reported by Vision (0...1), when a page was found.
    let confidence: Float?
    /// The flattened and enhanced page, or `source` when no page was found.
    let output: CGImage

    var detectedDocument: Bool { quad != nil }
}

enum DocumentRectifierError: LocalizedError {
    case unreadableImage
    case renderFailed

    var errorDescription: String? {
        switch self {
        case .unreadableImage: "The file could not be read as an image."
        case .renderFailed: "The corrected page could not be rendered."
        }
    }
}

// MARK: - Rectifier

/// Stateless apart from its `CIContext`, which Apple documents as thread-safe and expensive to create.
final class DocumentRectifier: @unchecked Sendable {
    static let shared = DocumentRectifier()

    /// Longest side after downsampling. 4096 px keeps text sharp for a page while bounding memory
    /// (a 48 MP photo would otherwise decode to ~190 MB of RGBA before any filtering).
    let maxPixelSize: Int
    /// Below this Vision confidence the photo is treated as "no document".
    let minimumConfidence: Float
    /// JPEG quality for output pages.
    let jpegQuality: CGFloat

    private let context: CIContext
    private let outputColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    init(maxPixelSize: Int = 4096, minimumConfidence: Float = 0.5, jpegQuality: CGFloat = 0.85) {
        self.maxPixelSize = maxPixelSize
        self.minimumConfidence = minimumConfidence
        self.jpegQuality = jpegQuality
        self.context = CIContext(options: [.cacheIntermediates: false])
    }

    // MARK: Full pipeline

    /// Runs the whole pipeline on encoded image data (JPEG, HEIC, PNG, …).
    func process(imageData: Data) async throws -> RectificationResult {
        let source = try loadUpright(imageData: imageData)
        return try await process(uprightImage: source)
    }

    /// Runs detection + correction on an image whose pixels are already upright.
    func process(uprightImage source: CGImage) async throws -> RectificationResult {
        guard let detection = await detectDocument(in: source) else {
            return RectificationResult(source: source, quad: nil, confidence: nil, output: source)
        }
        let corrected = rectify(source, quad: detection.quad)
        guard let output = context.createCGImage(corrected, from: corrected.extent.integral,
                                                 format: .RGBA8, colorSpace: outputColorSpace) else {
            throw DocumentRectifierError.renderFailed
        }
        return RectificationResult(source: source, quad: detection.quad,
                                   confidence: detection.confidence, output: output)
    }

    // MARK: Step 1 — load

    /// Decodes `imageData` with its EXIF orientation applied and its longest side capped at `maxPixelSize`.
    ///
    /// Using the ImageIO thumbnail path does both jobs at once and never decodes the full-size bitmap.
    /// Applying the orientation here is what keeps Vision's coordinates and Core Image's pixels in the
    /// same frame; skipping it is how you get corners that are rotated 90° from the page.
    func loadUpright(imageData: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil) else {
            throw DocumentRectifierError.unreadableImage
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = props?[kCGImagePropertyPixelWidth] as? Int ?? maxPixelSize
        let height = props?[kCGImagePropertyPixelHeight] as? Int ?? maxPixelSize
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,   // apply EXIF orientation
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), maxPixelSize),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw DocumentRectifierError.unreadableImage
        }
        return image
    }

    // MARK: Step 2 — detect

    struct Detection: Sendable {
        let quad: DocumentQuad
        let confidence: Float
    }

    /// Finds the page with Vision. Tries the Swift Vision API first and falls back to the older
    /// `VNDetectDocumentSegmentationRequest` if it throws. Returns `nil` when nothing usable is found.
    func detectDocument(in image: CGImage) async -> Detection? {
        let raw: Detection?
        #if targetEnvironment(simulator)
        // Vision's document-segmentation model does not work in the iOS Simulator: it returns the same
        // bogus quad (a strip along the bottom of the frame, high confidence) for every input, while the
        // identical code is correct on device and on macOS. Classic rectangle detection is not a neural
        // model and does work there, so the simulator uses it to keep test mode and tests meaningful.
        raw = try? await detectWithRectangles(image)
        #else
        do {
            raw = try await detectWithSwiftVision(image)
        } catch {
            raw = try? detectWithLegacyVision(image)
        }
        #endif
        guard let raw, raw.confidence >= minimumConfidence, raw.quad.isPlausibleNormalized() else {
            return nil
        }
        return raw
    }

    private func detectWithSwiftVision(_ image: CGImage) async throws -> Detection? {
        let request = DetectDocumentSegmentationRequest()
        guard let observation = try await request.perform(on: image) else { return nil }
        let quad = DocumentQuad(topLeft: observation.topLeft.cgPoint,
                                topRight: observation.topRight.cgPoint,
                                bottomRight: observation.bottomRight.cgPoint,
                                bottomLeft: observation.bottomLeft.cgPoint)
        return Detection(quad: quad, confidence: observation.confidence)
    }

    private func detectWithLegacyVision(_ image: CGImage) throws -> Detection? {
        let request = VNDetectDocumentSegmentationRequest()
        try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
        guard let observation = request.results?.first else { return nil }
        let quad = DocumentQuad(topLeft: observation.topLeft, topRight: observation.topRight,
                                bottomRight: observation.bottomRight, bottomLeft: observation.bottomLeft)
        return Detection(quad: quad, confidence: observation.confidence)
    }

    /// Edge-based rectangle detection. Only used in the Simulator (see `detectDocument(in:)`).
    func detectWithRectangles(_ image: CGImage) async throws -> Detection? {
        var request = DetectRectanglesRequest()
        request.minimumAspectRatio = 0.3          // allow long receipts as well as A4 / Letter
        request.maximumAspectRatio = 1
        request.minimumSize = 0.2                 // page must span a fifth of the frame
        request.quadratureToleranceDegrees = 45   // photos taken at an angle
        request.minimumConfidence = 0.5
        request.maximumObservations = 1
        guard let observation = try await request.perform(on: image).first else { return nil }
        let quad = DocumentQuad(topLeft: observation.topLeft.cgPoint,
                                topRight: observation.topRight.cgPoint,
                                bottomRight: observation.bottomRight.cgPoint,
                                bottomLeft: observation.bottomLeft.cgPoint)
        return Detection(quad: quad, confidence: observation.confidence)
    }

    // MARK: Step 3 + 4 — correct and enhance

    /// Flattens the page inside `quad` (normalized, lower-left origin) and cleans it up.
    func rectify(_ image: CGImage, quad: DocumentQuad) -> CIImage {
        let input = CIImage(cgImage: image)
        let q = quad.inCoreImageSpace(extent: input.extent)

        let perspective = CIFilter.perspectiveCorrection()
        perspective.inputImage = input
        perspective.topLeft = q.topLeft
        perspective.topRight = q.topRight
        perspective.bottomRight = q.bottomRight
        perspective.bottomLeft = q.bottomLeft
        perspective.crop = true
        guard let flattened = perspective.outputImage else { return input }

        let enhancer = CIFilter.documentEnhancer()
        enhancer.inputImage = flattened
        enhancer.amount = 1
        let enhanced = enhancer.outputImage ?? flattened

        // Move to the origin so downstream consumers get a plain 0,0-based image.
        return enhanced.transformed(by: CGAffineTransform(translationX: -enhanced.extent.minX,
                                                          y: -enhanced.extent.minY))
    }

    // MARK: Encoding

    /// JPEG-encodes an image (sRGB, no orientation tag — pixels are already upright).
    func jpegData(from image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw DocumentRectifierError.renderFailed
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw DocumentRectifierError.renderFailed }
        return data as Data
    }
}
