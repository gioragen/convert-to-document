import SwiftUI

@MainActor @Observable
final class ConversionModel {
    enum Phase: Equatable {
        case preparing(total: Int)
        case converting(current: Int, total: Int)
        case ready(pages: Int)
        /// Waiting on the Files save dialog. `title`/`note` explain why it opened.
        case choosingDestination(title: String, note: String)
        /// Written into the Settings folder.
        case saved(folder: String, fileName: String)
        case failed(String)
    }

    var phase: Phase = .preparing(total: 0)
}

/// The small sheet shown while photos are converted.
struct ConversionView: View {
    let model: ConversionModel
    let dismiss: () -> Void

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemGroupedBackground))
                .animation(.smooth(duration: 0.25), value: model.phase)
                .navigationTitle("Convert to Document")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    // The error and "Saved" views have their own button; one is enough.
                    if !model.phase.hasOwnButton {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel", action: dismiss)
                        }
                    }
                }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .saved(let folder, let fileName):
            SavedCard(folder: folder, fileName: fileName, done: dismiss)
                .padding(.horizontal, 24)
                .transition(.scale(scale: 0.96).combined(with: .opacity))
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't Make the PDF", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Close", action: dismiss)
                    .buttonStyle(.borderedProminent)
            }
        default:
            ProgressCard(phase: model.phase)
                .padding(.horizontal, 24)
        }
    }
}

/// "Saved to <folder>" confirmation for Save directly + a chosen folder.
private struct SavedCard: View {
    let folder: String
    let fileName: String
    let done: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(Color.green.gradient, in: Circle())
                .symbolEffect(.bounce, options: .nonRepeating)

            VStack(spacing: 6) {
                Text("Saved to \(folder)")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text(fileName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }

            Button(action: done) {
                Text("Done").frame(maxWidth: 200)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(28)
        .frame(maxWidth: 360)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct ProgressCard: View {
    let phase: ConversionModel.Phase

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: phase.isWaitingForUser ? "doc.richtext" : "doc.viewfinder")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(
                    LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.75)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .contentTransition(.symbolEffect(.replace))

            VStack(spacing: 6) {
                Text(phase.title)
                    .font(.headline)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(phase.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if let fraction = phase.fraction {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .frame(maxWidth: 260)
            } else if !phase.isWaitingForUser {
                ProgressView()
            }
        }
        .padding(28)
        .frame(maxWidth: 360)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

extension ConversionModel.Phase {
    var title: String {
        switch self {
        case .preparing: "Getting photos…"
        case .converting(let current, let total) where total > 1: "Converting \(current) of \(total)…"
        case .converting: "Converting…"
        case .ready: "Opening your PDF…"
        case .choosingDestination(let title, _): title
        case .saved, .failed: ""
        }
    }

    var subtitle: String {
        switch self {
        case .preparing, .converting: "Finding each page and straightening it."
        case .ready(let pages): pages == 1 ? "Your 1-page PDF is ready." : "Your \(pages)-page PDF is ready."
        case .choosingDestination(_, let note): note
        case .saved, .failed: ""
        }
    }

    /// Determinate progress for multi-photo shares: pages finished so far.
    var fraction: Double? {
        if case .converting(let current, let total) = self, total > 1 {
            return Double(current - 1) / Double(total)
        }
        return nil
    }

    var hasOwnButton: Bool {
        switch self {
        case .failed, .saved: return true
        default: return false
        }
    }

    var isWaitingForUser: Bool {
        switch self {
        case .ready, .choosingDestination: return true
        default: return false
        }
    }
}

#Preview("Converting") {
    let model = ConversionModel()
    model.phase = .converting(current: 2, total: 5)
    return ConversionView(model: model) {}
}

#Preview("Saved") {
    let model = ConversionModel()
    model.phase = .saved(folder: "Scans", fileName: "Scan 2026-12-01 at 15.04.pdf")
    return ConversionView(model: model) {}
}

#Preview("Failed") {
    let model = ConversionModel()
    model.phase = .failed("One of the photos couldn't be read.")
    return ConversionView(model: model) {}
}
