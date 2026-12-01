import Foundation
import os
import OSLog
import UniformTypeIdentifiers

let actionLog = Logger(subsystem: "dev.gyoza.converttodocument", category: "action")

enum ConversionError: LocalizedError {
    case noImages
    case unreadableAttachment

    var errorDescription: String? {
        switch self {
        case .noImages: "There were no photos to convert."
        case .unreadableAttachment: "One of the photos couldn't be read."
        }
    }
}

/// Turns shared photos into one PDF, one page per photo.
///
/// Built for the share extension's memory limit (~120 MB): each photo is copied to a file first
/// (no `UIImage`, no full-size `Data` in memory), then decoded downsampled, processed, appended to
/// the PDF as JPEG and released before the next one starts.
struct ScanConverter: Sendable {
    /// Default sizing (long edge ≤ 3000 px, decoded at a power-of-two scale) keeps one page's peak
    /// well under the extension limit; see `DocumentRectifier.decodeLongEdge`.
    let rectifier = DocumentRectifier()

    struct Result: Sendable {
        let pdfURL: URL
        let pageCount: Int
        let pagesDetected: Int
    }

    /// - Parameter progress: called on the main actor with (1-based index being converted, total).
    func convert(providers: [NSItemProvider], workDirectory: URL, date: Date,
                 progress: @escaping @MainActor @Sendable (Int, Int) -> Void) async throws -> Result {
        guard !providers.isEmpty else { throw ConversionError.noImages }
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)

        let pdfURL = workDirectory.appendingPathComponent(ScanPDFWriter.fileName(for: date))
        let writer = try ScanPDFWriter(url: pdfURL)
        var detected = 0

        for (index, provider) in providers.enumerated() {
            try Task.checkCancellation()
            await progress(index + 1, providers.count)

            let input = try await Self.copyImage(from: provider, into: workDirectory, index: index)
            defer { try? FileManager.default.removeItem(at: input) }

            let available = os_proc_available_memory()
            let maxPixelSize = DocumentRectifier.maxPixelSize(availableMemory: available)
            let page = try await rectifier.processPage(fileURL: input, maxPixelSize: maxPixelSize)
            try autoreleasepool { try writer.addPage(jpeg: page.jpeg) }
            if page.detectedDocument { detected += 1 }

            let memory = MemoryProbe.read()
            actionLog.info("page \(index + 1)/\(providers.count) detected=\(page.detectedDocument) maxPixelSize=\(maxPixelSize) available=\(MemoryProbe.megabytes(UInt64(available))) MB footprint=\(MemoryProbe.megabytes(memory.current)) MB peak=\(MemoryProbe.megabytes(memory.peak)) MB")
        }
        writer.close()
        let memory = MemoryProbe.read()
        actionLog.notice("PDF done: \(writer.pageCount) pages, \(detected) rectified, peak footprint \(MemoryProbe.megabytes(memory.peak)) MB")
        return Result(pdfURL: pdfURL, pageCount: writer.pageCount, pagesDetected: detected)
    }

    /// Deletes work folders left behind by earlier runs. Normally each run cleans up after itself,
    /// but if iOS kills the extension (memory, or the user force-quits the host app) while the save
    /// dialog is open, its PDF would otherwise sit in the extension's private tmp until iOS purges it.
    /// Only UUID-named folders are touched — the ones `ActionViewController` creates.
    static func removeStaleWorkDirectories() {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        guard let entries = try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
        for entry in entries where UUID(uuidString: entry.lastPathComponent) != nil {
            try? fm.removeItem(at: entry)
        }
    }

    /// Copies the attachment's image file into `directory`. The URL handed to the completion handler
    /// is only valid inside it, so the copy has to happen there.
    static func copyImage(from provider: NSItemProvider, into directory: URL, index: Int) async throws -> URL {
        let typeID = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true }
            ?? UTType.image.identifier
        let ext = UTType(typeID)?.preferredFilenameExtension ?? "img"
        let destination = directory.appendingPathComponent("input-\(index).\(ext)")

        do {
            return try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadFileRepresentation(forTypeIdentifier: typeID) { url, error in
                    guard let url else {
                        continuation.resume(throwing: error ?? ConversionError.unreadableAttachment)
                        return
                    }
                    do {
                        try FileManager.default.copyItem(at: url, to: destination)
                        continuation.resume(returning: destination)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } catch {
            // Some hosts (e.g. an in-memory screenshot) only offer data. Fall back to that.
            actionLog.info("file representation failed (\(error.localizedDescription)); trying data")
            return try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadDataRepresentation(forTypeIdentifier: typeID) { data, error in
                    guard let data else {
                        continuation.resume(throwing: error ?? ConversionError.unreadableAttachment)
                        return
                    }
                    do {
                        try data.write(to: destination)
                        continuation.resume(returning: destination)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }
}

/// Reads this process's physical memory footprint — the number iOS compares to the extension limit.
/// `peak` is the kernel's lifetime high-water mark, so it catches spikes between samples.
enum MemoryProbe {
    static func read() -> (current: UInt64, peak: UInt64) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }
        return (info.phys_footprint, UInt64(info.ledger_phys_footprint_peak))
    }

    static func megabytes(_ bytes: UInt64) -> Int { Int(bytes / 1_048_576) }
}
