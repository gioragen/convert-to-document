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

    /// Upper bound for the long side after downsampling. The actual size is the photo's long side
    /// halved until it fits (see `decodeLongEdge`): 12 MP → 2016 px, 24 MP → 2856 px, 48 MP → 2016 px.
    let maxPixelSize: Int
    /// Below this Vision confidence the photo is treated as "no document".
    let minimumConfidence: Float
    /// JPEG quality for output pages.
    let jpegQuality: CGFloat

    private let context: CIContext
    private let outputColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    // Note: keep Core Image's default (half-float) working format. An 8-bit working format would
    // save memory, but CIDocumentEnhancer then leaves the paper visibly grey (measured: mean page
    // brightness 222 vs 251 out of 255 in the iOS Simulator).
    init(maxPixelSize: Int = 3000, minimumConfidence: Float = 0.5, jpegQuality: CGFloat = 0.85) {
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

    // MARK: One page, low memory (share extension)

    struct Page: Sendable {
        /// The finished page as JPEG (rectified, or the upright original when no page was found).
        let jpeg: Data
        /// Whether a page was found and corrected.
        let detectedDocument: Bool
    }

    /// Processes one image file into JPEG data, keeping as little as possible alive at once.
    ///
    /// Only one bitmap ever exists: the file is decoded *unrotated* at a ½ᵏ scale (the decoder does
    /// that while decoding, without a full-size buffer). The EXIF orientation is then handed to Vision
    /// and applied lazily by Core Image (`oriented(_:)`), instead of baking a second, rotated copy.
    /// Core Image renders straight to JPEG. Bitmaps are freed before this returns, so a caller looping
    /// over many photos stays flat.
    ///
    /// - Parameter maxPixelSize: overrides the instance's limit for this page (the share extension
    ///   lowers it when the system reports little memory left).
    func processPage(fileURL: URL, maxPixelSize: Int? = nil) async throws -> Page {
        let limit = maxPixelSize ?? self.maxPixelSize
        let (pixels, orientation) = try autoreleasepool { try loadForPage(fileURL: fileURL, maxPixelSize: limit) }
        let detection = await detectDocument(in: pixels, orientation: orientation)
        return try autoreleasepool {
            let upright = CIImage(cgImage: pixels).oriented(orientation)
            let output = detection.map { rectify(upright, quad: $0.quad) } ?? upright
            let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
            guard let jpeg = context.jpegRepresentation(of: output, colorSpace: outputColorSpace,
                                                        options: [quality: jpegQuality]) else {
                throw DocumentRectifierError.renderFailed
            }
            return Page(jpeg: jpeg, detectedDocument: detection != nil)
        }
    }

    /// Decodes for `processPage`: unrotated pixels plus the orientation needed to display them upright.
    ///
    /// JPEG and HEIC are decoded with `kCGImageSourceSubsampleFactor`, which yields the reduced bitmap
    /// directly. Measured in the Simulator for a 24 MP JPEG: 29 MB, against 66 MB through the thumbnail
    /// path (which decodes, then resamples and rotates into a second buffer). Other formats, or images
    /// that would need more than ⅛, go through the thumbnail path and come back already upright.
    func loadForPage(fileURL: URL, maxPixelSize: Int? = nil) throws -> (CGImage, CGImagePropertyOrientation) {
        let maxPixelSize = maxPixelSize ?? self.maxPixelSize
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw DocumentRectifierError.unreadableImage
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let longEdge = max(width, height)
        let factor = longEdge > 0 ? Self.subsampleFactor(sourceLongEdge: longEdge, maxPixelSize: maxPixelSize) : 0
        let type = (CGImageSourceGetType(source) as String?).flatMap { UTType($0) }
        let subsamplable = type.map { $0.conforms(to: .jpeg) || $0.conforms(to: .heic) || $0.conforms(to: .heif) } ?? false

        if subsamplable, (1...8).contains(factor) {
            let options: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true,
                                            kCGImageSourceSubsampleFactor: factor]
            if let image = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary),
               max(image.width, image.height) <= maxPixelSize {
                let raw = (props?[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init)
                return (image, raw ?? .up)
            }
        }
        return (try loadUpright(source: source, maxPixelSize: maxPixelSize), .up)
    }

    /// Size limit for the next page, from the memory the system says is left before the extension
    /// limit (`os_proc_available_memory`). Measured page spikes in the Simulator: ~22 MB for a 12 MP
    /// photo, ~46 MB for 24 MP at full size. If the headroom is smaller than that plus a margin, decode
    /// smaller rather than risk being killed mid-share. 0 means "no limit reported" (Simulator, macOS).
    static func maxPixelSize(availableMemory: Int) -> Int {
        guard availableMemory > 0 else { return 3000 }
        switch availableMemory / 1_048_576 {
        case 80...: return 3000    // 12 MP → 2016 px, 24 MP → 2856 px
        case 45..<80: return 2048  // 12 MP → 2016 px, 24 MP → 1428 px
        default: return 1500       // 12 MP → 1008 px: still a readable page
        }
    }

    /// The decoder scale (1, 2, 4, 8, …) that brings `sourceLongEdge` within `maxPixelSize`.
    static func subsampleFactor(sourceLongEdge: Int, maxPixelSize: Int) -> Int {
        var factor = 1
        while (sourceLongEdge + factor - 1) / factor > maxPixelSize { factor *= 2 }
        return factor
    }

    // MARK: Step 1 — load

    /// Same as `loadUpright(imageData:)`, reading from a file without loading it into memory first.
    func loadUpright(fileURL: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw DocumentRectifierError.unreadableImage
        }
        return try loadUpright(source: source)
    }

    /// Decodes `imageData` with its EXIF orientation applied and its longest side capped at `maxPixelSize`.
    ///
    /// The ImageIO thumbnail path does both jobs in one call. Applying the orientation here is what keeps
    /// Vision's coordinates and Core Image's pixels in the same frame; skipping it is how you get corners
    /// that are rotated 90° from the page. (Used by the app; the share extension uses `loadForPage`,
    /// which avoids the extra rotated buffer this path allocates.)
    func loadUpright(imageData: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil) else {
            throw DocumentRectifierError.unreadableImage
        }
        return try loadUpright(source: source)
    }

    private func loadUpright(source: CGImageSource, maxPixelSize: Int? = nil) throws -> CGImage {
        let maxPixelSize = maxPixelSize ?? self.maxPixelSize
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = props?[kCGImagePropertyPixelWidth] as? Int ?? maxPixelSize
        let height = props?[kCGImagePropertyPixelHeight] as? Int ?? maxPixelSize
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,   // apply EXIF orientation
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.decodeLongEdge(sourceLongEdge: max(width, height),
                                                                     maxPixelSize: maxPixelSize),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw DocumentRectifierError.unreadableImage
        }
        return image
    }

    /// The long edge to decode to: the source's long edge halved until it is at most `maxPixelSize`.
    ///
    /// JPEG and HEIC decoders can scale by ½, ¼, ⅛ while decoding, at almost no memory cost. Any other
    /// ratio makes ImageIO decode the full-size bitmap first and resample it: 48 MB for a 12 MP photo,
    /// ~98 MB for 24 MP. Measured in the Simulator, that cut the peak for one 12 MP JPEG from 120 MB to
    /// 42 MB, which is what keeps the share extension under its ~120 MB limit.
    static func decodeLongEdge(sourceLongEdge: Int, maxPixelSize: Int) -> Int {
        var edge = max(sourceLongEdge, 1)
        while edge > maxPixelSize { edge = (edge + 1) / 2 }
        return edge
    }

    // MARK: Step 2 — detect

    struct Detection: Sendable {
        let quad: DocumentQuad
        let confidence: Float
    }

    /// Finds the page with Vision. Tries the Swift Vision API first and falls back to the older
    /// `VNDetectDocumentSegmentationRequest` if it throws. Returns `nil` when nothing usable is found.
    ///
    /// - Parameter orientation: how to rotate `image` to display it upright. Vision applies it, and the
    ///   returned corners are normalized to the upright image — the same frame as `CIImage.oriented(_:)`.
    func detectDocument(in image: CGImage, orientation: CGImagePropertyOrientation = .up) async -> Detection? {
        let raw: Detection?
        #if targetEnvironment(simulator)
        // Vision's document-segmentation model does not work in the iOS Simulator: it returns the same
        // bogus quad (a strip along the bottom of the frame, high confidence) for every input, while the
        // identical code is correct on device and on macOS. Classic rectangle detection is not a neural
        // model and does work there, so the simulator uses it to keep test mode and tests meaningful.
        raw = try? await detectWithRectangles(image, orientation: orientation)
        #else
        do {
            raw = try await detectWithSwiftVision(image, orientation: orientation)
        } catch {
            raw = try? detectWithLegacyVision(image, orientation: orientation)
        }
        #endif
        guard let raw, raw.confidence >= minimumConfidence, raw.quad.isPlausibleNormalized() else {
            return nil
        }
        return raw
    }

    private func detectWithSwiftVision(_ image: CGImage, orientation: CGImagePropertyOrientation) async throws -> Detection? {
        let request = DetectDocumentSegmentationRequest()
        guard let observation = try await request.perform(on: image, orientation: orientation) else { return nil }
        let quad = DocumentQuad(topLeft: observation.topLeft.cgPoint,
                                topRight: observation.topRight.cgPoint,
                                bottomRight: observation.bottomRight.cgPoint,
                                bottomLeft: observation.bottomLeft.cgPoint)
        return Detection(quad: quad, confidence: observation.confidence)
    }

    private func detectWithLegacyVision(_ image: CGImage, orientation: CGImagePropertyOrientation) throws -> Detection? {
        let request = VNDetectDocumentSegmentationRequest()
        try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
        guard let observation = request.results?.first else { return nil }
        let quad = DocumentQuad(topLeft: observation.topLeft, topRight: observation.topRight,
                                bottomRight: observation.bottomRight, bottomLeft: observation.bottomLeft)
        return Detection(quad: quad, confidence: observation.confidence)
    }

    /// Edge-based rectangle detection. Only used in the Simulator (see `detectDocument(in:)`).
    func detectWithRectangles(_ image: CGImage, orientation: CGImagePropertyOrientation = .up) async throws -> Detection? {
        var request = DetectRectanglesRequest()
        request.minimumAspectRatio = 0.3          // allow long receipts as well as A4 / Letter
        request.maximumAspectRatio = 1
        request.minimumSize = 0.2                 // page must span a fifth of the frame
        request.quadratureToleranceDegrees = 45   // photos taken at an angle
        request.minimumConfidence = 0.5
        request.maximumObservations = 1
        guard let observation = try await request.perform(on: image, orientation: orientation).first else { return nil }
        let quad = DocumentQuad(topLeft: observation.topLeft.cgPoint,
                                topRight: observation.topRight.cgPoint,
                                bottomRight: observation.bottomRight.cgPoint,
                                bottomLeft: observation.bottomLeft.cgPoint)
        return Detection(quad: quad, confidence: observation.confidence)
    }

    // MARK: Step 3 + 4 — correct and enhance

    /// Flattens the page inside `quad` (normalized, lower-left origin) and cleans it up.
    func rectify(_ image: CGImage, quad: DocumentQuad) -> CIImage {
        rectify(CIImage(cgImage: image), quad: quad)
    }

    /// Same, for an upright `CIImage` (e.g. one rotated lazily with `oriented(_:)`).
    func rectify(_ input: CIImage, quad: DocumentQuad) -> CIImage {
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
