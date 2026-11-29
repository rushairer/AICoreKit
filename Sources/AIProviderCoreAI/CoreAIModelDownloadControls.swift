import SwiftUI

/// Shared controls for optional, user-initiated model delivery. Hosts retain
/// execution-mode policy and lifecycle UI; no download starts automatically.
@MainActor
public struct CoreAIModelDownloadControls: View {
    @ObservedObject private var store: CoreAIModelSettingsStore
    private let allowsDownload: Bool

    public init(store: CoreAIModelSettingsStore, allowsDownload: Bool = true) {
        self.store = store
        self.allowsDownload = allowsDownload
    }

    public var body: some View {
        if store.modelDelivery != nil {
            if case let .downloading(fraction) = store.downloadState {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: fraction)
                    Text("Verified model download", bundle: .module)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button(role: .cancel) {
                        store.cancelModelDownload()
                    } label: {
                        Text("Cancel download", bundle: .module)
                    }
                    .buttonStyle(.borderless)
                }
            } else if allowsDownload && store.state == .missingModel {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Download the model once over Wi-Fi. First preparation is still required after download.", bundle: .module)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if store.downloadState == .sourceUnavailable {
                        Text("Model download is not available yet.", bundle: .module)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    } else if store.downloadState == .failed {
                        Text("Model download failed. Please retry.", bundle: .module)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    Button {
                        store.startModelDownload()
                    } label: {
                        Label {
                            Text("Download local model", bundle: .module)
                        } icon: {
                            Image(systemName: "arrow.down.circle")
                        }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("aicorekit-download-model")
                }
            }
        }
    }
}
