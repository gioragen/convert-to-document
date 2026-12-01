import SwiftUI

/// The app's only screen: how to set up the Shortcut, and a test bench for one photo.
struct ContentView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    HeaderView()
                    SetupCard()
                    TryItCard()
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
            Text("Turn a photo of a page into a clean, flat PDF — right from the share sheet.")
                .font(.title3.weight(.medium))
                .multilineTextAlignment(.center)
            Text("This app adds one Shortcuts action, **Rectify Document**. A Shortcut you build once does the rest.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 8)
        .padding(.horizontal, 8)
    }
}

// MARK: - Setup

private struct SetupStep: Identifiable {
    let id: Int
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
}

private struct SetupCard: View {
    @Environment(\.openURL) private var openURL

    private let steps: [SetupStep] = [
        .init(id: 1, symbol: "plus.square.on.square", title: "Create a Shortcut",
              detail: "In Shortcuts, tap **+** and name it **Convert to Document**."),
        .init(id: 2, symbol: "square.and.arrow.up", title: "Receive images from the share sheet",
              detail: "Shortcut details (ⓘ) → turn on **Show in Share Sheet**, accept **Images** only."),
        .init(id: 3, symbol: "doc.viewfinder", title: "Add **Rectify Document**",
              detail: "Search for it; it uses the **Shortcut Input**."),
        .init(id: 4, symbol: "doc.richtext", title: "Add **Make PDF**",
              detail: "It takes the output of Rectify Document. One page per photo."),
        .init(id: 5, symbol: "folder", title: "Add **Save File**",
              detail: "Turn on **Ask Where to Save** to get the Files location picker."),
    ]

    var body: some View {
        Card(title: "Set up the Shortcut", symbol: "wand.and.stars") {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(steps) { step in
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

                Text("Then share any photo, pick **Convert to Document**, and choose where to save the PDF.")
                    .font(.footnote)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Button {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                } label: {
                    Label("Open Shortcuts", systemImage: "arrow.up.forward.app")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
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
            Text("Results are close to, but not pixel-identical with, the Files/Notes camera scanner — Apple's own scanner filters are private. There is no manual corner adjustment yet: if a page isn't found, the photo is passed through unchanged.")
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
