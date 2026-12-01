import PhotosUI
import SwiftUI

/// Test bench: pick one photo, run the same pipeline the Shortcuts action uses, compare before/after.
struct TryItCard: View {
    @State private var model = TryItModel()
    @State private var pickerItem: PhotosPickerItem?
    @State private var side: Side = .after

    enum Side: String, CaseIterable, Identifiable {
        case before = "Original", after = "Document"
        var id: Self { self }
    }

    var body: some View {
        Card(title: "Try it on a photo", symbol: "photo.badge.checkmark") {
            VStack(alignment: .leading, spacing: 14) {
                Text("Runs the same page detection and straightening as the share action, so you can check that your page is found.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                content
                    .animation(.smooth(duration: 0.3), value: model.phase)

                let pickerTitle = model.phase == .idle ? "Choose a Photo" : "Choose Another Photo"
                PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                    Label(pickerTitle, systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(model.phase == .working)
            }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            side = .after
            Task { await model.run(on: item) }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle:
            Placeholder(symbol: "doc.text.viewfinder", text: "Pick a photo with a page in it.")
        case .working:
            Placeholder(symbol: nil, text: "Finding the page…")
        case .failed(let message):
            Placeholder(symbol: "exclamationmark.triangle", text: message)
        case .done:
            if let result = model.result {
                resultView(result)
            }
        }
    }

    @ViewBuilder private func resultView(_ result: RectificationResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            StatusChip(result: result)

            if result.detectedDocument {
                Picker("Show", selection: $side) {
                    ForEach(Side.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            ZStack {
                if side == .before || !result.detectedDocument {
                    ImageWithQuad(image: result.source, quad: result.quad)
                        .transition(.opacity)
                } else {
                    Image(decorative: result.output, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: 460)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.quaternary))
            .animation(.easeInOut(duration: 0.25), value: side)
            .accessibilityLabel(side == .before ? "Original photo" : "Rectified document")

            Text(sizeCaption(result))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
    }

    private func sizeCaption(_ r: RectificationResult) -> String {
        "Input \(r.source.width)×\(r.source.height) → output \(r.output.width)×\(r.output.height)"
    }
}

// MARK: - Pieces

/// The original photo with the detected page outline drawn on top.
private struct ImageWithQuad: View {
    let image: CGImage
    let quad: DocumentQuad?

    var body: some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .scaledToFit()
            .overlay {
                if let quad {
                    GeometryReader { proxy in
                        // Vision gives lower-left-origin normalized points; SwiftUI draws top-left-origin.
                        let q = quad.inTopLeftSpace(size: proxy.size)
                        let outline = Path { p in
                            p.addLines(q.corners)
                            p.closeSubpath()
                        }
                        outline.fill(Color.accentColor.opacity(0.18))
                        outline.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                        ForEach(Array(q.corners.enumerated()), id: \.offset) { _, corner in
                            Circle()
                                .fill(.white)
                                .stroke(Color.accentColor, lineWidth: 2.5)
                                .frame(width: 12, height: 12)
                                .position(corner)
                        }
                    }
                }
            }
    }
}

private struct StatusChip: View {
    let result: RectificationResult

    var body: some View {
        let found = result.detectedDocument
        Label {
            if found, let c = result.confidence {
                Text("Page found · \(Int((c * 100).rounded()))% confidence")
            } else {
                Text("No page found — this photo would pass through unchanged")
            }
        } icon: {
            Image(systemName: found ? "checkmark.circle.fill" : "questionmark.circle.fill")
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(found ? Color.green : Color.orange)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background((found ? Color.green : Color.orange).opacity(0.12), in: Capsule())
    }
}

private struct Placeholder: View {
    let symbol: String?
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(.tertiary)
            } else {
                ProgressView().controlSize(.large)
            }
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 180)
        .background(Color(.tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Model

@MainActor @Observable
final class TryItModel {
    enum Phase: Equatable {
        case idle, working, done
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var result: RectificationResult?

    func run(on item: PhotosPickerItem) async {
        phase = .working
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                phase = .failed("Couldn't load that photo.")
                return
            }
            let result = try await DocumentRectifier.shared.process(imageData: data)
            self.result = result
            phase = .done
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}
