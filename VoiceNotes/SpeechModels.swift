import SwiftUI

struct SpeechModels: View {
    @ObservedObject var session: RecordingSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Freococo").font(.headline)
                        Text(verbatim: "freococo/myanmar_asr").font(.subheadline).foregroundStyle(.secondary)
                        Text("Included · Live dictation").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    OptionalModelRow(session: session, assets: .raj)
                    OptionalModelRow(session: session, assets: .nara)
                }
            }
            .accessibilityIdentifier("speechModelsList")
            .navigationTitle("Speech Models")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("closeSpeechModels")
                }
            }
        }
    }
}

private struct OptionalModelRow: View {
    @ObservedObject var session: RecordingSession
    @ObservedObject var assets: ModelAssets
    @State private var confirmingRemoval = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { modelHeading }
                    VStack(alignment: .leading, spacing: 4) { modelHeading }
                }
                Text(verbatim: assets.pack.model.repositoryID)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Text(assets.pack.downloadBytes, format: .byteCount(style: .decimal, allowedUnits: [.mb]))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if assets.state == .absent {
                        Spacer(minLength: 4)
                        Button("Download") { assets.download() }
                            .accessibilityIdentifier("download-" + assets.pack.key)
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                    }
                }
            }
            .padding(.vertical, 4)

            switch assets.state {
            case .absent:
                EmptyView()
            case .downloading:
                ProgressView(value: assets.progress) { Text("Downloading…") }
                    currentValueLabel: { Text(assets.progress, format: .percent.precision(.fractionLength(0))) }
                Button("Cancel Download", role: .cancel) { assets.remove() }
                    .accessibilityIdentifier("cancel-" + assets.pack.key)
            case .checking:
                ProgressView("Checking model…")
            case .failed(let reason):
                Text(reason).font(.footnote).foregroundStyle(.secondary)
                Button("Retry Download") { assets.download() }
                Button("Remove Download", role: .destructive) { confirmingRemoval = true }
            case .ready:
                Toggle("Enable model", isOn: Binding(get: { assets.enabled }, set: { enabled in
                    assets.setEnabled(enabled)
                    if !enabled { session.disabled(assets.pack.model) }
                }))
                Button("Remove model", role: .destructive) { confirmingRemoval = true }
            }
        }.buttonStyle(.borderless)
        .alert("Remove \(assets.pack.model.name)?", isPresented: $confirmingRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                let wasEnabled = assets.enabled
                assets.remove()
                if wasEnabled { session.disabled(assets.pack.model) }
            }
        } message: {
            Text("You can download this model again.")
        }
    }

    @ViewBuilder private var modelHeading: some View {
        Text(verbatim: assets.pack.model.name).font(.headline)
        if assets.pack.model == .raj {
            Text("Recommended")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.tint.opacity(0.12), in: Capsule())
        }
    }
}
