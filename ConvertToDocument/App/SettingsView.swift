import SwiftUI
import UniformTypeIdentifiers

/// Settings the share action follows. Stored in the App Group so the extension can read them.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model = SettingsModel()
    @State private var pickingFolder = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("After converting", selection: $model.afterConverting) {
                        Label("Open in preview", systemImage: "doc.richtext").tag(AfterConverting.preview)
                        Label("Save directly", systemImage: "square.and.arrow.down").tag(AfterConverting.saveDirectly)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("After converting")
                } footer: {
                    Text(model.afterConverting == .preview
                         ? "The PDF opens in the viewer. Share, print, mark up or save it from there."
                         : "No preview. The PDF is saved right away.")
                }

                Section {
                    DestinationRow(title: "Ask every time", subtitle: "Choose a folder in the Files dialog each time.",
                                   systemImage: "questionmark.folder", selected: model.folderName == nil)
                        .contentShape(Rectangle())
                        .onTapGesture { model.clearFolder() }
                        .accessibilityAddTraits(.isButton)

                    if let name = model.folderName {
                        DestinationRow(title: name, subtitle: "Every PDF goes here.",
                                       systemImage: "folder.fill", selected: true)
                    }

                    Button(model.folderName == nil ? "Choose Folder…" : "Change Folder…") {
                        pickingFolder = true
                    }

                    if model.folderName != nil {
                        Button("Reset to Ask Every Time", role: .destructive) { model.clearFolder() }
                    }
                } header: {
                    Text("Save to")
                } footer: {
                    Text(saveFooter)
                }

                if let problem = model.problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
                model.folderPicked(result)
            }
            .animation(.smooth(duration: 0.25), value: model.folderName)
            .animation(.smooth(duration: 0.25), value: model.afterConverting)
        }
    }

    private var saveFooter: String {
        switch (model.afterConverting, model.folderName) {
        case (.preview, nil): "In the viewer, use Share → Save to Files."
        case (.preview, let name?): "The viewer gets a one-tap “Save to \(name)” button. Share still works too."
        case (.saveDirectly, nil): "The Files save dialog opens after converting."
        case (.saveDirectly, let name?): "Saved straight to “\(name)” with no dialog. If the folder can't be reached, the save dialog opens instead."
        }
    }
}

private struct DestinationRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.body)
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if selected {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .transition(.opacity)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

@MainActor @Observable
final class SettingsModel {
    private let store = ScanSettingsStore()

    var afterConverting: AfterConverting {
        didSet { store.afterConverting = afterConverting }
    }
    private(set) var folderName: String?
    private(set) var problem: String?

    init() {
        afterConverting = store.afterConverting
        folderName = store.folderName
        // Warn early if the saved folder no longer resolves (deleted, permission gone).
        if folderName != nil, (try? store.resolveFolder()) == nil {
            problem = "“\(folderName ?? "")” can't be reached. Choose it again, or the save dialog will be used."
        }
    }

    func folderPicked(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            do {
                try store.setFolder(url)
                folderName = store.folderName
                problem = nil
            } catch {
                problem = "Couldn't use that folder: \(error.localizedDescription)"
            }
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError {
                problem = error.localizedDescription
            }
        }
    }

    func clearFolder() {
        store.clearFolder()
        folderName = nil
        problem = nil
    }
}

#Preview {
    SettingsView()
}
