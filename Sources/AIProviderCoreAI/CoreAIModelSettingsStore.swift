import Combine

@MainActor
public final class CoreAIModelSettingsStore:
    ObservableObject
{
    public let profile:
        CoreAIModelProfile

    @Published
    public private(set) var state:
        CoreAIModelLifecycleState

    public let modelDelivery: CoreAIModelDelivery?
    @Published public private(set) var downloadState: CoreAIModelDownloadState = .idle
    private var downloadTask: Task<Void, Never>?

    private let lifecycleController:
        CoreAIModelLifecycleController

    private var observationTask:
        Task<Void, Never>?

    public init(
        profile:
            CoreAIModelProfile,
        lifecycleController:
            CoreAIModelLifecycleController,
        initialState:
            CoreAIModelLifecycleState =
                .notPrepared,
        modelDelivery: CoreAIModelDelivery? = nil
    ) {
        self.modelDelivery = modelDelivery
        self.profile =
            profile
        self.lifecycleController =
            lifecycleController
        self.state =
            modelDelivery == nil ? initialState : .unavailable

        observationTask =
            Task { [weak self] in
                let changes =
                    await lifecycleController
                    .stateChanges(includeCurrentState: false)

                _ = await self?.refreshState()

                for await lifecycleState
                    in changes
                {
                    guard
                        !Task.isCancelled,
                        let self
                    else {
                        return
                    }

                    self.state =
                        lifecycleState
                }
            }
    }

    deinit {
        observationTask?
            .cancel()
        downloadTask?.cancel()
    }

    public func startModelDownload() {
        guard let modelDelivery, downloadTask == nil, state == .missingModel else { return }
        downloadState = .downloading(0)
        downloadTask = Task { [weak self] in
            guard let self else { return }
            defer { self.downloadTask = nil }
            do {
                try await modelDelivery.install { [weak self] fraction in
                    await self?.setDownloadProgress(fraction)
                }
                _ = await self.refreshState()
                self.downloadState = .installed
            } catch {
                if Task.isCancelled || error is CancellationError {
                    self.downloadState = .idle
                } else if (error as? CoreAIModelDeliveryError) == .sourceUnavailable {
                    self.downloadState = .sourceUnavailable
                } else {
                    self.downloadState = .failed
                }
            }
        }
    }

    public func cancelModelDownload() {
        downloadTask?.cancel()
    }

    private func setDownloadProgress(_ fraction: Double) {
        downloadState = .downloading(fraction)
    }

    @discardableResult
    public func refreshState()
        async -> CoreAIModelLifecycleState
    {
        let refreshed =
            await lifecycleController
            .currentState()

        state =
            refreshed

        return refreshed
    }

    @discardableResult
    public func bootstrapIfPrepared()
        async throws -> Bool
    {
        try await lifecycleController
            .bootstrapIfPrepared()
    }

    public func preparePersistentResources()
        async throws
    {
        try await lifecycleController
            .preparePersistentResources()
    }

    public func loadPreparedResources()
        async throws
    {
        try await lifecycleController
            .loadPreparedResources()
    }

    public func ensureReady()
        async throws
    {
        try await lifecycleController
            .ensureReady()
    }

    public func unload()
        async throws
    {
        try await lifecycleController
            .unload()
    }

    public func clearPreparationCache()
        async throws
    {
        try await lifecycleController
            .clearPreparationCache()
    }
}
