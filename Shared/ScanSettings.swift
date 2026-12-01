import Foundation

// Settings shared by the app (where they are edited) and the share extension (which follows them).
// They live in the App Group's UserDefaults, the one store both processes can read.

/// What happens once the PDF is made.
enum AfterConverting: String, CaseIterable, Identifiable, Sendable {
    /// Show the PDF in Quick Look; the user shares or saves from there.
    case preview
    /// Skip the preview and save straight away.
    case saveDirectly

    var id: Self { self }
}

/// What the share extension does with a finished PDF. Pure function of the settings, so it's unit-tested.
enum FinishAction: Equatable, Sendable {
    /// Quick Look. `quickSaveFolder` adds a one-tap "Save to <folder>" button.
    case preview(quickSaveFolder: String?)
    /// The Files "where to save" dialog.
    case askWhereToSave
    /// Write into the chosen folder with no dialog, then confirm.
    case saveToFolder(String)

    static func decide(after: AfterConverting, folderName: String?) -> FinishAction {
        switch (after, folderName) {
        case (.preview, let folder): .preview(quickSaveFolder: folder)
        case (.saveDirectly, nil): .askWhereToSave
        case (.saveDirectly, let folder?): .saveToFolder(folder)
        }
    }
}

/// Reads and writes the shared settings.
///
/// The folder is stored as bookmark data, not a path: a bookmark survives the folder being renamed or
/// moved and carries the access grant the user gave in the folder picker, which the extension needs
/// to write there from its own sandbox.
struct ScanSettingsStore: @unchecked Sendable {
    static let appGroupID = "group.dev.gyoza.converttodocument"

    private enum Key {
        static let afterConverting = "afterConverting"
        static let folderBookmark = "saveFolderBookmark"
        static let folderName = "saveFolderName"
    }

    let defaults: UserDefaults

    /// The App Group store. Falls back to standard defaults if the group isn't available
    /// (unsigned Simulator test builds); the app and extension then just don't share settings.
    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults ?? UserDefaults(suiteName: Self.appGroupID) ?? .standard
    }

    var afterConverting: AfterConverting {
        get { defaults.string(forKey: Key.afterConverting).flatMap(AfterConverting.init) ?? .preview }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.afterConverting) }
    }

    /// Display name of the chosen folder, or nil for "Ask every time".
    var folderName: String? {
        defaults.data(forKey: Key.folderBookmark) == nil ? nil : defaults.string(forKey: Key.folderName)
    }

    var finishAction: FinishAction {
        FinishAction.decide(after: afterConverting, folderName: folderName)
    }

    /// Saves a folder the user picked. `url` must be the security-scoped URL from the folder picker.
    func setFolder(_ url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        defaults.set(bookmark, forKey: Key.folderBookmark)
        defaults.set(url.lastPathComponent, forKey: Key.folderName)
    }

    /// Back to "Ask every time".
    func clearFolder() {
        defaults.removeObject(forKey: Key.folderBookmark)
        defaults.removeObject(forKey: Key.folderName)
    }

    /// Resolves the saved folder. Throws `FolderError` if it's gone or can't be reached.
    /// A stale bookmark (folder moved/renamed) is refreshed in place.
    func resolveFolder() throws -> URL {
        guard let data = defaults.data(forKey: Key.folderBookmark) else { throw FolderError.notSet }
        var stale = false
        let url: URL
        do {
            url = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        } catch {
            throw FolderError.unreachable(defaults.string(forKey: Key.folderName) ?? "the folder", error)
        }
        if url.lastPathComponent != defaults.string(forKey: Key.folderName) {
            defaults.set(url.lastPathComponent, forKey: Key.folderName)   // folder was renamed
        }
        if stale {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            if let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                defaults.set(fresh, forKey: Key.folderBookmark)
                defaults.set(url.lastPathComponent, forKey: Key.folderName)
            }
        }
        return url
    }

    enum FolderError: LocalizedError {
        case notSet
        case unreachable(String, Error)

        var errorDescription: String? {
            switch self {
            case .notSet: "No folder is set."
            case .unreachable(let name, _): "“\(name)” can't be reached."
            }
        }
    }
}

/// Copies a finished PDF into a folder chosen in Settings.
enum FolderSaver {
    /// Copies `file` into `folder`, adding " 2", " 3"… to the name if it's taken. Returns the new file's URL.
    /// Uses the folder's security scope and file coordination, as required for File Provider locations
    /// (iCloud Drive, other apps' folders).
    static func save(_ file: URL, into folder: URL) throws -> URL {
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: folder.path])
        }

        var coordinationError: NSError?
        var result: Result<URL, Error> = .failure(CocoaError(.fileWriteUnknown))
        NSFileCoordinator().coordinate(writingItemAt: folder, options: [], error: &coordinationError) { dir in
            do {
                let target = uniqueDestination(for: file.lastPathComponent, in: dir)
                try FileManager.default.copyItem(at: file, to: target)
                result = .success(target)
            } catch {
                result = .failure(error)
            }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    /// "Scan … .pdf" → "Scan … 2.pdf" → "Scan … 3.pdf" … until the name is free.
    static func uniqueDestination(for name: String, in folder: URL,
                                  exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var n = 2
        while exists(candidate) {
            candidate = folder.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }
}
