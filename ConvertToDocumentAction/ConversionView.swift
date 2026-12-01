import SwiftUI

@MainActor @Observable
final class ConversionModel {
    enum Phase: Equatable {
        case preparing(total: Int)
        case converting(current: Int, total: Int)
        case ready(pages: Int)
        case savingMarkup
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
                    // On failure the error view has its own Close button; one is enough.
                    if !model.phase.isFailure {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel", action: dismiss)
                        }
                    }
                }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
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
        case .savingMarkup: "Save your marked-up PDF"
        case .failed: ""
        }
    }

    var subtitle: String {
        switch self {
        case .preparing, .converting: "Finding each page and straightening it."
        case .ready(let pages): pages == 1 ? "Your 1-page PDF is ready." : "Your \(pages)-page PDF is ready."
        case .savingMarkup: "Choose where to keep it, or cancel to discard the markup."
        case .failed: ""
        }
    }

    /// Determinate progress for multi-photo shares: pages finished so far.
    var fraction: Double? {
        if case .converting(let current, let total) = self, total > 1 {
            return Double(current - 1) / Double(total)
        }
        return nil
    }

    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }

    var isWaitingForUser: Bool {
        switch self {
        case .ready, .savingMarkup: return true
        default: return false
        }
    }
}

#Preview("Converting") {
    let model = ConversionModel()
    model.phase = .converting(current: 2, total: 5)
    return ConversionView(model: model) {}
}

#Preview("Failed") {
    let model = ConversionModel()
    model.phase = .failed("One of the photos couldn't be read.")
    return ConversionView(model: model) {}
}
