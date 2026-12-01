import SwiftUI

/// The app's only screen. The app exists to host the share action, so this just shows where to find it.
struct ContentView: View {
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 28) {
                        Header()
                        ShareSheetPreview()
                        EditActionsHint()
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 24)
                    .padding(.bottom, 56)   // sit a little above the optical centre
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .background(Color(.systemGroupedBackground))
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

// MARK: - Pieces

private struct Header: View {
    var body: some View {
        VStack(spacing: 10) {
            Text("Convert to Document")
                .font(.largeTitle.weight(.bold))
                .multilineTextAlignment(.center)
            Text("Share photos → **Convert to Document**")
                .font(.title3)
                .multilineTextAlignment(.center)
            Text("Each photo becomes a flat, clean page in one PDF.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 12)
        .accessibilityElement(children: .combine)
    }
}

/// A real screenshot of the share sheet's action list, with the row outlined. Light and dark versions
/// come from the asset catalog (made by tools/make-share-row-image.swift).
private struct ShareSheetPreview: View {
    var body: some View {
        Image("ShareSheetRow")
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.10), radius: 18, y: 8)
            .accessibilityLabel("The share sheet's action list, with Convert to Document highlighted")
    }
}

private struct EditActionsHint: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "questionmark.circle")
                .foregroundStyle(.secondary)
            Text("Not in the list? Scroll to the bottom of the share sheet, tap **Edit Actions…**, and add **Convert to Document** to Favorites.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    ContentView()
}
