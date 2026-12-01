import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ConvertToDocument

@Suite("PDF builder")
struct ScanPDFWriterTests {
    @Test("One page per image, in order, each sized to its image")
    func pageCountAndSizes() throws {
        let url = try temporaryPDFURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let images = [(3000, 2250), (2250, 3000), (1000, 1000)]   // landscape, portrait, square
        let writer = try ScanPDFWriter(url: url)
        for (w, h) in images { try writer.addPage(jpeg: try jpegFixture(width: w, height: h)) }
        writer.close()
        #expect(writer.pageCount == 3)

        let pdf = try #require(CGPDFDocument(url as CFURL))
        #expect(pdf.numberOfPages == 3)
        let sizes = (1...3).map { pdf.page(at: $0)!.getBoxRect(.mediaBox).size }
        #expect(sizes[0] == CGSize(width: 842, height: 632))   // 842 × 2250/3000 = 631.5 → 632
        #expect(sizes[1] == CGSize(width: 632, height: 842))
        #expect(sizes[2] == CGSize(width: 842, height: 842))
    }

    @Test("Page size keeps the image's aspect ratio with an 842 pt long edge")
    func pageSizeMath() {
        #expect(ScanPDFWriter.pageSize(pixelWidth: 1240, pixelHeight: 1754) == CGSize(width: 595, height: 842)) // A4 at 150 dpi
        #expect(ScanPDFWriter.pageSize(pixelWidth: 4000, pixelHeight: 1000) == CGSize(width: 842, height: 211))
        #expect(ScanPDFWriter.pageSize(pixelWidth: 0, pixelHeight: 0) == CGSize(width: 842, height: 842))
    }

    @Test("JPEG pages are embedded as-is, so the PDF is about the size of its JPEGs")
    func jpegPassthrough() throws {
        let url = try temporaryPDFURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let jpeg = try jpegFixture(width: 2000, height: 1500)
        let writer = try ScanPDFWriter(url: url)
        for _ in 0..<3 { try writer.addPage(jpeg: jpeg) }
        writer.close()
        let size = try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        // Raw RGB for 3 pages would be ~27 MB; Flate-compressed noise wouldn't shrink much either.
        #expect(size < jpeg.count * 3 + 64_000, "PDF is \(size) bytes for \(jpeg.count * 3) bytes of JPEG")
    }

    @Test("File name is 'Scan YYYY-MM-DD at HH.mm.pdf'")
    func fileName() {
        let date = Date(timeIntervalSince1970: 1_796_133_840) // 2026-12-01 14:04:00 UTC
        #expect(ScanPDFWriter.fileName(for: date, timeZone: TimeZone(identifier: "UTC")!) == "Scan 2026-12-01 at 14.04.pdf")
        #expect(ScanPDFWriter.fileName(for: date, timeZone: TimeZone(identifier: "Asia/Jerusalem")!) == "Scan 2026-12-01 at 16.04.pdf")
    }
}

// MARK: - Fixtures

private func temporaryPDFURL() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("test.pdf")
}

/// A noisy image (so JPEG has real work to do) encoded as JPEG.
private func jpegFixture(width: Int, height: Int) throws -> Data {
    let ctx = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let pixels = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
    var seed: UInt32 = 12345
    for i in 0..<(ctx.bytesPerRow * height) {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        pixels[i] = UInt8(truncatingIfNeeded: seed >> 24)
    }
    let image = try #require(ctx.makeImage())
    let data = NSMutableData()
    let dest = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    #expect(CGImageDestinationFinalize(dest))
    return data as Data
}
