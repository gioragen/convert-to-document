import AppIntents
import Foundation
import UniformTypeIdentifiers

/// Shortcuts action: "Rectify Document".
///
/// Takes photos, returns flattened + cleaned page images as JPEGs. It deliberately does only the step
/// Shortcuts can't: chaining Make PDF and Save File (Ask Where to Save) is left to Shortcuts itself,
/// so the user gets the system's own PDF builder and Files save dialog.
struct RectifyDocumentIntent: AppIntent {
    static let title: LocalizedStringResource = "Rectify Document"

    static let description = IntentDescription(
        "Finds the page in each photo, flattens and straightens it, and cleans it up like a scan. Photos without a detectable page are passed through unchanged.",
        categoryName: "Documents",
        searchKeywords: ["scan", "document", "deskew", "perspective", "flatten", "page"]
    )

    /// Run in the background; never bring the app to the front.
    static let openAppWhenRun = false

    @Parameter(
        title: "Images",
        description: "Photos that contain a document.",
        supportedContentTypes: [.image],
        inputConnectionBehavior: .connectToPreviousIntentResult
    )
    var images: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Rectify \(\.$images)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        let rectifier = DocumentRectifier.shared
        var output: [IntentFile] = []
        output.reserveCapacity(images.count)

        for (index, file) in images.enumerated() {
            // Process one image at a time and let its buffers go before the next: bounds peak memory
            // when a dozen 48 MP photos come in from the share sheet.
            let rectified: IntentFile? = try await {
                let result = try await rectifier.process(imageData: file.data)
                guard result.detectedDocument else { return nil }
                let jpeg = try rectifier.jpegData(from: result.output)
                return IntentFile(data: jpeg, filename: Self.outputName(for: file, index: index), type: .jpeg)
            }()
            // No page found: hand back the original file untouched.
            output.append(rectified ?? file)
        }
        return .result(value: output)
    }

    /// "IMG_1234.HEIC" -> "IMG_1234 (Document).jpg". Falls back to "Document 1.jpg".
    static func outputName(for file: IntentFile, index: Int) -> String {
        let base = (file.filename as NSString).deletingPathExtension
        return base.isEmpty ? "Document \(index + 1).jpg" : "\(base) (Document).jpg"
    }
}
