import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Entry point of the "Convert to Document" share-sheet action.
///
/// Flow: collect the shared images → convert them into one PDF (progress sheet) → Files
/// "where to save" picker → delete the temp file → finish. Errors stay on screen until dismissed.
final class ActionViewController: UIViewController, UIDocumentPickerDelegate {
    private let model = ConversionModel()
    private var work: Task<Void, Never>?
    private var workDirectory: URL?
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
                model.phase = .choosingDestination(pages: result.pageCount)
                presentSavePicker(for: result.pdfURL)
            } catch is CancellationError {
                // userDismissed() already finished the request.
            } catch {
                actionLog.error("conversion failed: \(error.localizedDescription)")
                model.phase = .failed(error.localizedDescription)
            }
        }
    }

    private func presentSavePicker(for pdfURL: URL) {
        let picker = UIDocumentPickerViewController(forExporting: [pdfURL], asCopy: true)
        picker.delegate = self
        picker.shouldShowFileExtensions = true
        present(picker, animated: true)
    }

    // MARK: UIDocumentPickerDelegate

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        // asCopy: the picker has already written its own copy, so ours can go.
        finish(cancelled: false)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finish(cancelled: true)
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
