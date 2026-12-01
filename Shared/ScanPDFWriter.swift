import CoreGraphics
import Foundation
import ImageIO

/// Writes a multi-page PDF, one page per image, streaming pages to disk as they are added.
///
/// Pages are drawn from JPEG-backed `CGImage`s, so Core Graphics embeds the JPEG bytes as-is
/// (DCTDecode) instead of re-compressing raw pixels: the PDF stays about the size of its JPEGs, and
/// no page has to stay in memory after it has been written.
///
/// Page size: same aspect ratio as the image, long edge 842 pt (the long edge of A4). Sizing pages by
/// pixels at 72 dpi would make a 12 MP photo a 42-inch page, which prints and previews badly.
final class ScanPDFWriter {
    static let pageLongEdge: CGFloat = 842

    let url: URL
    private(set) var pageCount = 0
    private let context: CGContext
    private var isClosed = false

    init(url: URL) throws {
        let info: [CFString: Any] = [kCGPDFContextCreator: "Convert to Document"]
        guard let context = CGContext(url as CFURL, mediaBox: nil, info as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        self.url = url
        self.context = context
    }

    deinit { close() }

    /// Adds one page holding `jpeg`, scaled to fill the page.
    func addPage(jpeg: Data) throws {
        precondition(!isClosed, "addPage after close")
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw DocumentRectifierError.unreadableImage
        }
        var mediaBox = CGRect(origin: .zero, size: Self.pageSize(pixelWidth: image.width, pixelHeight: image.height))
        context.beginPage(mediaBox: &mediaBox)
        context.interpolationQuality = .high
        context.draw(image, in: mediaBox)
        context.endPage()
        pageCount += 1
    }

    /// Finishes the file. Safe to call more than once.
    func close() {
        guard !isClosed else { return }
        context.closePDF()
        isClosed = true
    }

    /// Page size in points for an image: same aspect ratio, long edge `pageLongEdge`.
    static func pageSize(pixelWidth: Int, pixelHeight: Int) -> CGSize {
        let w = CGFloat(max(pixelWidth, 1)), h = CGFloat(max(pixelHeight, 1))
        let scale = pageLongEdge / max(w, h)
        // Whole points keep viewers from reporting sizes like 595.9999.
        return CGSize(width: (w * scale).rounded(), height: (h * scale).rounded())
    }

    /// "Scan 2026-12-01 at 15.04.pdf" — matches the naming style of screenshots and Notes scans.
    static func fileName(for date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")   // fixed digits, no locale surprises
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm"
        return "Scan \(formatter.string(from: date)).pdf"
    }
}
