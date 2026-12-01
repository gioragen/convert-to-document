import AppIntents

/// Registers "Rectify Document" as an App Shortcut so it shows up in the Shortcuts app and Spotlight
/// as soon as the app is installed — no need to open the app first.
struct ConvertToDocumentShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RectifyDocumentIntent(),
            phrases: [
                "Rectify document with \(.applicationName)",
                "Straighten a document with \(.applicationName)",
            ],
            shortTitle: "Rectify Document",
            systemImageName: "doc.viewfinder"
        )
    }

    static let shortcutTileColor: ShortcutTileColor = .blue
}
