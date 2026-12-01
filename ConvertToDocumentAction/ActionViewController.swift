import QuickLook
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Entry point of the "Convert to Document" share-sheet action.
///
/// Flow: collect the shared images → convert them into one PDF (progress sheet) → show it in Quick Look,
/// the system PDF viewer, where the user can mark it up, share it, print it or save it to Files →
/// on close, delete the temp file and finish. Errors stay on screen until dismissed.
///
/// Markup: Quick Look's ✓ button both saves the markup *and* closes the viewer, so a user who marks up
/// and taps ✓ never gets to share the edited file. When that happens, the Files save dialog is offered
/// for the marked-up PDF before finishing, so edits aren't silently thrown away.
final class ActionViewController: UIViewController, QLPreviewControllerDataSource,
                                  @preconcurrency QLPreviewControllerDelegate, UIDocumentPickerDelegate {
    private let model = ConversionModel()
    private var work: Task<Void, Never>?
    private var workDirectory: URL?
    private var previewItem: ScanPreviewItem?
    /// The PDF's modification date as written by the converter, to detect Markup edits later.
    private var originalModificationDate: Date?
    private var finished = false

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: ConversionView(model: model) { [weak self] in
            self?.userDismissed()
        })
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        startConversion()
    }

    // MARK: Conversion

    private func startConversion() {
        // NSItemProvider isn't marked Sendable, but its load methods are built to be called from any
        // thread; the converter only calls those.
        nonisolated(unsafe) let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        ScanConverter.removeStaleWorkDirectories()
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        workDirectory = directory
        model.phase = .preparing(total: providers.count)

        work = Task { [model] in
            do {
                let result = try await ScanConverter().convert(
                    providers: providers, workDirectory: directory, date: .now
                ) { current, total in
                    model.phase = .converting(current: current, total: total)
                }
                model.phase = .ready(pages: result.pageCount)
                presentPreview(of: result.pdfURL)
            } catch is CancellationError {
                // userDismissed() already finished the request.
            } catch {
                actionLog.error("conversion failed: \(error.localizedDescription)")
                model.phase = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: Quick Look

    private func presentPreview(of pdfURL: URL) {
        previewItem = ScanPreviewItem(url: pdfURL)
        originalModificationDate = Self.coordinatedModificationDate(of: pdfURL)
        let preview = QLPreviewController()
        preview.dataSource = self
        preview.delegate = self
        preview.modalPresentationStyle = .fullScreen
        present(preview, animated: true)
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
        previewItem == nil ? 0 : 1
    }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        previewItem!   // numberOfPreviewItems is 0 without one
    }

    /// Markup edits are written back into the temp PDF itself, so whatever the user then shares or
    /// saves from Quick Look's share button is the marked-up file.
    func previewController(_ controller: QLPreviewController, editingModeFor previewItem: QLPreviewItem) -> QLPreviewItemEditingMode {
        .updateContents
    }

    /// Quick Look calls this on its file-coordination thread, not the main thread. Under Swift 6 a
    /// main-actor method called there traps ("Block was expected to execute on queue
    /// com.apple.main-thread"), so it's nonisolated and only logs. Whether the PDF changed is decided
    /// on dismiss from the file itself, which doesn't depend on callback order.
    nonisolated func previewController(_ controller: QLPreviewController, didUpdateContentsOf previewItem: QLPreviewItem) {
        actionLog.info("markup written to the PDF")
    }

    /// Quick Look closes via its × or ✓ button, and its share sheet sits on top of it — so a save or
    /// share started from inside Quick Look has always ended before this runs.
    func previewControllerDidDismiss(_ controller: QLPreviewController) {
        let url = previewItem?.previewItemURL
        // A coordinated read waits for any write Quick Look is still doing (it saves markup through
        // NSFileCoordinator), so the file is complete before it is offered for saving or deleted.
        let markedUp = url.map { Self.coordinatedModificationDate(of: $0) != originalModificationDate } ?? false
        let memory = MemoryProbe.read()
        actionLog.notice("preview closed, markup=\(markedUp), peak footprint \(MemoryProbe.megabytes(memory.peak)) MB")
        if markedUp, let url {
            presentSavePicker(for: url)   // finishes from the picker's delegate callbacks
        } else {
            finish(cancelled: false)
        }
    }

    private static func coordinatedModificationDate(of url: URL) -> Date? {
        var date: Date?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: nil) { readURL in
            date = try? readURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }
        return date
    }

    // MARK: Save marked-up PDF

    private func presentSavePicker(for pdfURL: URL) {
        model.phase = .savingMarkup
        let picker = UIDocumentPickerViewController(forExporting: [pdfURL], asCopy: true)
        picker.delegate = self
        picker.shouldShowFileExtensions = true
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        finish(cancelled: false)   // asCopy: the picker already wrote its own copy
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finish(cancelled: false)   // the user chose not to keep the markup; the PDF was still made
    }

    // MARK: Finishing

    /// Cancel (while converting) or Close (after an error).
    private func userDismissed() {
        work?.cancel()
        finish(cancelled: true)
    }

    private func finish(cancelled: Bool) {
        guard !finished else { return }
        finished = true
        if let workDirectory { try? FileManager.default.removeItem(at: workDirectory) }
        if cancelled {
            extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
        } else {
            extensionContext?.completeRequest(returningItems: nil)
        }
    }
}

/// The PDF as Quick Look sees it. The title is the file name without ".pdf"; the share sheet uses the
/// file itself, so saved and shared copies are named "Scan YYYY-MM-DD at HH.mm.pdf".
final class ScanPreviewItem: NSObject, QLPreviewItem {
    let previewItemURL: URL?
    let previewItemTitle: String?

    init(url: URL) {
        previewItemURL = url
        previewItemTitle = url.deletingPathExtension().lastPathComponent
    }
}
