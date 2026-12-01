import SwiftUI

/// The app's only screen: how to use the share action, a test bench for one photo, and the
/// optional Shortcuts route.
struct ContentView: View {
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    HeaderView()
                    HowToUseCard()
                    TryItCard()
                    ShortcutsCard()
                    CaveatsFooter()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Convert to Document")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showingSettings = true } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $showingSettings) { SettingsView() }
        }
    }
}

// MARK: - Header

private struct HeaderView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.viewfinder")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 68, height: 68)
                .background(
                    LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.75)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .accessibilityHidden(true)
            Text("Turn photos of pages into a clean, flat PDF — right from the share sheet.")
                .font(.title3.weight(.medium))
                .multilineTextAlignment(.center)
            Text("Nothing to set up. You can close this app; it only needs to stay installed.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 8)
        .padding(.horizontal, 8)
    }
}

// MARK: - How to use

private struct HowToUseCard: View {
    private let steps: [Step] = [
        .init(id: 1, symbol: "photo.on.rectangle", title: "Select photos",
              detail: "In **Photos** or **Files**, pick one photo of a page, or up to 20."),
        .init(id: 2, symbol: "square.and.arrow.up", title: "Share → **Convert to Document**",
              detail: "It's in the list of actions below the apps. Each photo becomes one straightened page."),
        .init(id: 3, symbol: "doc.richtext", title: "Check the PDF, then share or save",
              detail: "It opens in the PDF viewer. Use **Share** to save to Files, print, mail or mark it up. To skip the viewer or always save to one folder, tap the gear."),
    ]

    var body: some View {
        Card(title: "How to use it", symbol: "hand.tap") {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(steps) { StepRow(step: $0) }

                VStack(alignment: .leading, spacing: 4) {
                    Label("Don't see it in the share sheet?", systemImage: "questionmark.circle")
                        .font(.footnote.weight(.semibold))
                    Text("iOS may hide new actions. Scroll to the bottom of the share sheet, tap **Edit Actions…**, then add **Convert to Document** to **Favorites** so it's always at the top.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }
}

// MARK: - Shortcuts (secondary)

private struct ShortcutsCard: View {
    @Environment(\.openURL) private var openURL
    @State private var expanded = false

    private let steps: [Step] = [
        .init(id: 1, symbol: "plus.square.on.square", title: "Create a Shortcut",
              detail: "In Shortcuts, tap **+** and name it."),
        .init(id: 2, symbol: "doc.viewfinder", title: "Add **Rectify Document**",
              detail: "Give it images, e.g. the **Shortcut Input** or **Select Photos**."),
        .init(id: 3, symbol: "doc.richtext", title: "Add **Make PDF**",
              detail: "It takes the output of Rectify Document. One page per photo."),
        .init(id: 4, symbol: "folder", title: "Add **Save File**",
              detail: "Turn on **Ask Where to Save** to get the Files location picker."),
    ]

    var body: some View {
        Card(title: "Use in Shortcuts", symbol: "wand.and.stars") {
            VStack(alignment: .leading, spacing: 14) {
                Text("Optional. The **Rectify Document** action is also available in Shortcuts, for automations or to combine with other steps.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                DisclosureGroup(isExpanded: $expanded.animation(.smooth(duration: 0.3))) {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(steps) { StepRow(step: $0) }
                        Button {
                            if let url = URL(string: "shortcuts://") { openURL(url) }
                        } label: {
                            Label("Open Shortcuts", systemImage: "arrow.up.forward.app")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }
                    .padding(.top, 12)
                } label: {
                    Text("Build a Shortcut")
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }
}

// MARK: - Steps

private struct Step: Identifiable {
    let id: Int
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
}

private struct StepRow: View {
    let step: Step

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(step.id)")
                .font(.footnote.weight(.bold).monospacedDigit())
                .foregroundStyle(Color.accentColor)
                .frame(width: 24, height: 24)
                .background(Color.accentColor.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Label { Text(step.title).font(.subheadline.weight(.semibold)) } icon: {
                    Image(systemName: step.symbol).foregroundStyle(.secondary)
                }
                .labelStyle(TrailingIconLabelStyle())
                Text(step.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Title first, small icon after — keeps the step titles aligned on their leading edge.
private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
            configuration.icon.font(.caption)
        }
    }
}

// MARK: - Caveats

private struct CaveatsFooter: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Good to know")
                .font(.footnote.weight(.semibold))
            Text("Results are close to, but not pixel-identical with, the Files/Notes camera scanner — Apple's own scanner filters are private. There is no manual corner adjustment yet: if a page isn't found, the photo goes into the PDF unchanged.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.bottom, 24)
    }
}

// MARK: - Card container

struct Card<Content: View>: View {
    let title: LocalizedStringKey
    let symbol: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .foregroundStyle(.primary)
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

#Preview {
    ContentView()
}
