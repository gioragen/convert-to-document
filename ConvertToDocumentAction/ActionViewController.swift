import QuickLook
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Entry point of the "Convert to Document" share-sheet action.
///
/// Flow: collect the shared images → convert them into one PDF (progress sheet) → finish according to
/// Settings (`FinishAction`):
/// - **preview**: Quick Look, where the user shares, prints, marks up or saves. With a folder set, a
///   "Save to <folder>" button saves there in one tap.
/// - **askWhereToSave**: the Files save dialog.
/// - **saveToFolder**: written into the Settings folder with no dialog, then a "Saved to" confirmation.
/// If the Settings folder can't be reached, the save dialog opens instead, with a one-line reason —
/// the PDF is never dropped. The temp folder is deleted when the request finishes.
final class ActionViewController: UIViewController, QLPreviewControllerDataSource,
                                  @preconcurrency QLPreviewControllerDelegate, UIDocumentPickerDelegate {
    private let model = ConversionModel()
    private let settings = ScanSettingsStore()
    private var work: Task<Void, Never>?
    private var workDirectory: URL?
    private var previewItem: ScanPreviewItem?
    /// The PDF's modification date as written by the converter, to detect Markup edits later.
    private var originalModificationDate: Date?
    /// Set when "Save to <folder>" closes Quick Look, so the dismiss callback doesn't also finish.
    private var savingFromPreview = false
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
                finishConversion(pdf: result.pdfURL)
            } catch is CancellationError {
                // userDismissed() already finished the request.
            } catch {
                actionLog.error("conversion failed: \(error.localizedDescription)")
                model.phase = .failed(error.localizedDescription)
            }
        }
    }

    private func finishConversion(pdf: URL) {
        let action = settings.finishAction
        actionLog.info("finish action: \(String(describing: action), privacy: .public)")
        switch action {
        case .preview(let folder):
            presentPreview(of: pdf, quickSaveFolder: folder)
        case .askWhereToSave:
            presentSavePicker(for: pdf, title: "Choose where to save", note: "Pick a folder in Files.")
        case .saveToFolder:
            saveToSettingsFolder(pdf)
        }
    }

    // MARK: Save to the Settings folder

    /// Writes the PDF into the folder chosen in Settings, then shows "Saved to". If the folder can't be
    /// resolved or written, falls back to the Files save dialog so the PDF is never lost.
    private func saveToSettingsFolder(_ pdf: URL) {
        do {
            let folder = try settings.resolveFolder()
            let saved = try FolderSaver.save(pdf, into: folder)
            actionLog.notice("saved to folder: \(saved.lastPathComponent, privacy: .public)")
            model.phase = .saved(folder: folder.lastPathComponent, fileName: saved.lastPathComponent)
        } catch {
            actionLog.error("folder save failed: \(error.localizedDescription, privacy: .public)")
            let name = settings.folderName ?? "The folder in Settings"
            // The save dialog covers the whole sheet, so the reason is shown first, in an alert with a
            // single way forward: the PDF is never dropped.
            let alert = UIAlertController(
                title: "Couldn't Save to “\(name)”",
                message: "The folder can't be reached. It may have been deleted, or iCloud may be offline. Choose where to save this PDF instead.",
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Choose Folder…", style: .default) { [weak self] _ in
                self?.presentSavePicker(for: pdf, title: "Choose where to save",
                                        note: "“\(name)” can't be reached, so pick a folder instead.")
            })
            model.phase = .choosingDestination(title: "Couldn't save to “\(name)”", note: "Choose where to save it instead.")
            present(alert, animated: true)
        }
    }

    // MARK: Quick Look

    private func presentPreview(of pdf: URL, quickSaveFolder: String?) {
        previewItem = ScanPreviewItem(url: pdf)
        originalModificationDate = Self.coordinatedModificationDate(of: pdf)
        let preview = QLPreviewController()
        preview.dataSource = self
        preview.delegate = self
        if let quickSaveFolder {
            let save = UIBarButtonItem(title: "Save to \(quickSaveFolder)",
                                       primaryAction: UIAction { [weak self] _ in self?.quickSave() })
            save.accessibilityHint = "Saves the PDF to \(quickSaveFolder) and closes."
            if #available(iOS 26, *) { save.style = .prominent } else { save.style = .done }
            preview.navigationItem.leftBarButtonItem = save
        }
        // Presented directly (not inside our own navigation controller) so Quick Look keeps its own
        // × / ✓ buttons; it shows items set on its navigationItem alongside them.
        preview.modalPresentationStyle = .fullScreen
        present(preview, animated: true)
    }

    /// "Save to <folder>" in Quick Look: close the viewer, then save (marked up or not).
    private func quickSave() {
        guard let url = previewItem?.previewItemURL else { return }
        savingFromPreview = true
        dismiss(animated: true) { [weak self] in
            // Coordinated read: wait for any Markup write Quick Look is still finishing.
            _ = Self.coordinatedModificationDate(of: url)
            self?.saveToSettingsFolder(url)
        }
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
        previewItem == nil ? 0 : 1
    }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        previewItem!   // numberOfPreviewItems is 0 without one
    }

    /// Markup edits are written back into the temp PDF itself, so whatever the user then shares or
    /// saves from Quick Look is the marked-up file.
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
    ///
    /// Markup: Quick Look's ✓ saves the markup *and* closes the viewer, so the user never got to share
    /// the edited file. It's then saved like "Save directly": to the Settings folder, or via the dialog.
    func previewControllerDidDismiss(_ controller: QLPreviewController) {
        guard !savingFromPreview else { return }
        let url = previewItem?.previewItemURL
        // A coordinated read waits for any write Quick Look is still doing (it saves markup through
        // NSFileCoordinator), so the file is complete before it is saved elsewhere or deleted.
        let markedUp = url.map { Self.coordinatedModificationDate(of: $0) != originalModificationDate } ?? false
        let memory = MemoryProbe.read()
        actionLog.notice("preview closed, markup=\(markedUp), peak footprint \(MemoryProbe.megabytes(memory.peak)) MB")
        guard markedUp, let url else { return finish(cancelled: false) }
        if settings.folderName != nil {
            saveToSettingsFolder(url)
        } else {
            presentSavePicker(for: url, title: "Save your marked-up PDF",
                              note: "Choose where to keep it, or cancel to discard the markup.")
        }
    }

    private static func coordinatedModificationDate(of url: URL) -> Date? {
        var date: Date?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: nil) { readURL in
            date = try? readURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }
        return date
    }

    // MARK: Files save dialog

    private func presentSavePicker(for pdf: URL, title: String, note: String) {
        model.phase = .choosingDestination(title: title, note: note)
        let picker = UIDocumentPickerViewController(forExporting: [pdf], asCopy: true)
        picker.delegate = self
        picker.shouldShowFileExtensions = true
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        finish(cancelled: false)   // asCopy: the picker already wrote its own copy
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finish(cancelled: true)
    }

    // MARK: Finishing

    /// Cancel (while converting), Close (after an error) or Done (after "Saved to").
    private func userDismissed() {
        work?.cancel()
        if case .saved = model.phase { finish(cancelled: false) } else { finish(cancelled: true) }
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
