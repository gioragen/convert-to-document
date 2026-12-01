import Foundation
import Testing
@testable import ConvertToDocument

@Suite("Settings → action")
struct FinishActionTests {
    @Test("Preview, ask every time → Quick Look, no quick-save button")
    func previewAsk() {
        #expect(FinishAction.decide(after: .preview, folderName: nil) == .preview(quickSaveFolder: nil))
    }

    @Test("Preview, folder set → Quick Look with a Save to <folder> button")
    func previewFolder() {
        #expect(FinishAction.decide(after: .preview, folderName: "Scans") == .preview(quickSaveFolder: "Scans"))
    }

    @Test("Save directly, ask every time → Files save dialog")
    func directAsk() {
        #expect(FinishAction.decide(after: .saveDirectly, folderName: nil) == .askWhereToSave)
    }

    @Test("Save directly, folder set → write to folder, no dialog")
    func directFolder() {
        #expect(FinishAction.decide(after: .saveDirectly, folderName: "Scans") == .saveToFolder("Scans"))
    }
}

@Suite("Settings store")
struct ScanSettingsStoreTests {
    private func freshStore() -> ScanSettingsStore {
        let name = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return ScanSettingsStore(defaults: defaults)
    }

    @Test("Defaults: open in preview, ask every time")
    func defaults() {
        let store = freshStore()
        #expect(store.afterConverting == .preview)
        #expect(store.folderName == nil)
        #expect(store.finishAction == .preview(quickSaveFolder: nil))
    }

    @Test("A folder round-trips through its bookmark, and Reset clears it")
    func folderRoundTrip() throws {
        let store = freshStore()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Scans-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        try store.setFolder(folder)
        store.afterConverting = .saveDirectly
        #expect(store.folderName == folder.lastPathComponent)
        #expect(store.finishAction == .saveToFolder(folder.lastPathComponent))
        #expect(try store.resolveFolder().standardizedFileURL.path == folder.standardizedFileURL.path)

        store.clearFolder()
        #expect(store.folderName == nil)
        #expect(store.finishAction == .askWhereToSave)
    }

    @Test("Saving into a folder that was deleted fails (so the extension falls back to the dialog)")
    func deletedFolderFails() throws {
        let store = freshStore()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Gone-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try store.setFolder(folder)
        try FileManager.default.removeItem(at: folder)

        let pdf = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        try Data("%PDF-1.4".utf8).write(to: pdf)
        defer { try? FileManager.default.removeItem(at: pdf) }

        #expect(throws: (any Error).self) {
            let resolved = try store.resolveFolder()
            _ = try FolderSaver.save(pdf, into: resolved)
        }
    }
}

@Suite("Folder saver")
struct FolderSaverTests {
    @Test("Name collisions get ' 2', ' 3'…")
    func uniqueNames() {
        let dir = URL(fileURLWithPath: "/tmp/x")
        let taken: Set<String> = ["Scan A.pdf", "Scan A 2.pdf"]
        let url = FolderSaver.uniqueDestination(for: "Scan A.pdf", in: dir) { taken.contains($0.lastPathComponent) }
        #expect(url.lastPathComponent == "Scan A 3.pdf")
        #expect(FolderSaver.uniqueDestination(for: "Scan B.pdf", in: dir) { _ in false }.lastPathComponent == "Scan B.pdf")
    }

    @Test("Copies the file into the folder and keeps the original")
    func copies() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let src = fm.temporaryDirectory.appendingPathComponent("Scan T.pdf")
        try Data("%PDF-1.4".utf8).write(to: src)
        defer { try? fm.removeItem(at: src) }

        let first = try FolderSaver.save(src, into: dir)
        let second = try FolderSaver.save(src, into: dir)
        #expect(first.lastPathComponent == "Scan T.pdf")
        #expect(second.lastPathComponent == "Scan T 2.pdf")
        #expect(fm.fileExists(atPath: src.path))
    }
}
