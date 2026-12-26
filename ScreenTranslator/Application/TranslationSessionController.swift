import Foundation
import Combine

/// Application-layer facade. Owns session state and serializes capture transitions.
/// It knows no presentation controllers; all dependencies are supplied at composition.
@MainActor
final class TranslationSessionController: TranslationSessionControlling {
    private let capture: any CaptureService
    private let frames: any FrameProcessing
    private let output: any TranslationOutputProcessing
    private let regionSelector: any RegionSelecting
    private let border: any RegionBorderDisplaying
    private let permission: any ScreenCaptureAuthorizing
    private let preferences: any SessionPreferences
    private let validateStart: () throws -> Void

    private let states: CurrentValueSubject<TranslationSessionState, Never>
    private let errors = PassthroughSubject<Error, Never>()
    var state: TranslationSessionState { states.value }
    var statePublisher: AnyPublisher<TranslationSessionState, Never> { states.removeDuplicates().eraseToAnyPublisher() }
    var errorPublisher: AnyPublisher<Error, Never> { errors.eraseToAnyPublisher() }

    private var selectedRegion: CaptureRegion?
    private var hardwareTask: Task<Void, Error>?
    private var generation = 0

    init(capture: any CaptureService, frames: any FrameProcessing, output: any TranslationOutputProcessing,
         regionSelector: any RegionSelecting, border: any RegionBorderDisplaying,
         permission: any ScreenCaptureAuthorizing, preferences: any SessionPreferences,
         validateStart: @escaping () throws -> Void = {}) {
        self.capture = capture
        self.frames = frames
        self.output = output
        self.regionSelector = regionSelector
        self.border = border
        self.permission = permission
        self.preferences = preferences
        self.validateStart = validateStart
        states = CurrentValueSubject(TranslationSessionState(configuration: preferences.load()))
        frames.onResults = { [weak self] items in
            guard let self, self.state.isActive else { return }
            self.output.submit(items)
        }
    }

    func start() async throws {
        guard state.canStart else { throw TranslationSessionError.busy }
        guard !state.needsRegion else { throw TranslationSessionError.regionRequired }
        do {
            try validateStart()
        } catch {
            errors.send(error)
            throw error
        }
        generation += 1
        let authorizationToken = generation
        setPhase(.starting)
        let granted = permission.authorizeCapture()
        guard generation == authorizationToken, state.phase == .starting else { throw CancellationError() }
        guard granted else {
            setPhase(.idle)
            throw TranslationSessionError.permissionDenied
        }
        let pending = launchCapture(reconfiguring: false)
        try await pending.value
    }

    func stop() async {
        if state.phase == .stopping {
            _ = await hardwareTask?.result
            return
        }
        guard state.phase != .idle else { return }
        let previous = hardwareTask
        previous?.cancel()
        generation += 1
        let token = generation
        setPhase(.stopping)
        regionSelector.cancel()
        frames.reset()
        output.stop()
        let operation = Task<Void, Error> { @MainActor [weak self] in
            _ = await previous?.result
            guard let self else { return }
            await self.capture.stop()
            if self.generation == token {
                self.hardwareTask = nil
                self.setPhase(.idle)
            }
        }
        hardwareTask = operation
        _ = await operation.result
    }

    @discardableResult
    func selectRegion() async -> Bool {
        guard !state.isSelectingRegion else { return false }
        if state.phase != .idle { await stop() }
        guard state.phase == .idle else { return false }
        var configuration = state.configuration
        configuration.selectScope(.selectedRegion)
        generation += 1
        let token = generation
        // Publish the scope and selecting phase together.
        changeState {
            $0.configuration = configuration
            $0.phase = .selectingRegion
        }
        preferences.save(configuration)
        let wasVisible = border.isVisible
        border.hide()
        let chosen = await regionSelector.select()
        guard token == generation, state.phase == .selectingRegion else { return false }
        if let chosen {
            selectedRegion = chosen
            showBorder(chosen)
        } else if let selectedRegion, wasVisible {
            showBorder(selectedRegion)
        }
        changeState {
            $0.hasSelectedRegion = selectedRegion != nil
            $0.phase = .idle
        }
        return chosen != nil
    }

    func useFullScreen() async {
        if state.phase != .idle { await stop() }
        guard state.phase == .idle else { return }
        selectedRegion = nil
        border.hide()
        var configuration = state.configuration
        configuration.selectScope(.fullScreen)
        changeState {
            $0.configuration = configuration
            $0.hasSelectedRegion = false
        }
        preferences.save(configuration)
    }

    func setMode(_ mode: TranslationMode) async {
        guard state.canChangeTranslationMode,
              state.configuration.mode != mode else { return }

        if state.phase == .running, mode.requiresRegion, !state.hasSelectedRegion {
            await selectRegionAndSwitchMode(mode)
            return
        }

        var configuration = state.configuration
        configuration.selectMode(mode)
        changeState { $0.configuration = configuration }
        preferences.save(configuration)

        // Scope did not change: the stream and OCR processor stay running.
        if state.phase == .running {
            output.switchMode(mode)
        }
    }

    /// Full-screen General Mode may keep translating during region selection.
    /// Commit the new scope/mode only after a rectangle has been chosen.
    private func selectRegionAndSwitchMode(_ mode: TranslationMode) async {
        guard state.phase == .running else { return }
        let token = generation
        setPhase(.selectingRegionWhileRunning)
        let chosen = await regionSelector.select()
        guard generation == token, state.phase == .selectingRegionWhileRunning else { return }

        guard let chosen else {
            // Esc leaves the current stream, configuration, and renderer unchanged.
            setPhase(.running)
            return
        }

        selectedRegion = chosen
        var configuration = state.configuration
        configuration.selectScope(.selectedRegion)
        configuration.selectMode(mode)
        changeState {
            $0.configuration = configuration
            $0.hasSelectedRegion = true
        }
        preferences.save(configuration)
        showBorder(chosen)

        // Only a change in capture geometry requires a hardware restart.
        let operation = launchCapture(reconfiguring: true)
        _ = await operation.result
    }

    func setTargetLanguage(_ language: TranslationTarget) {
        guard state.configuration.targetLanguage != language else { return }
        var configuration = state.configuration
        configuration.selectLanguage(language)
        changeState { $0.configuration = configuration }
        preferences.save(configuration)
        output.setTargetLanguage(language)
    }

    func toggleTranslationDisplay() {
        guard state.isActive else { return }
        output.toggle()
    }

    private func changeState(_ change: (inout TranslationSessionState) -> Void) {
        var next = state
        change(&next)
        states.send(next)
    }

    private func setPhase(_ phase: TranslationSessionState.Phase) {
        changeState { $0.phase = phase }
    }

    private func showBorder(_ region: CaptureRegion) {
        border.show(region) { [weak self] adjusted in
            self?.regionDidResize(adjusted)
        }
    }

    private func regionDidResize(_ region: CaptureRegion) {
        guard state.configuration.scope == .selectedRegion else { return }
        selectedRegion = region
        guard state.phase == .running || state.phase == .reconfiguring else {
            // A resize during initial startup is applied when that startup finishes.
            return
        }
        _ = launchCapture(reconfiguring: true)
    }

    /// Every operation waits for the previous one to finish. Even a delayed/cancelled
    /// ScreenCaptureKit startup cannot overwrite or stop a newer stream.
    private func launchCapture(reconfiguring: Bool) -> Task<Void, Error> {
        let previous = hardwareTask
        previous?.cancel()
        generation += 1
        let token = generation
        let mode = state.configuration.mode
        let region = state.configuration.scope == .selectedRegion ? selectedRegion : nil
        setPhase(reconfiguring ? .reconfiguring : .starting)
        frames.reset()
        output.stop()

        let operation = Task<Void, Error> { @MainActor [weak self] in
            _ = await previous?.result
            guard let self, self.generation == token, !Task.isCancelled else { throw CancellationError() }

            await self.capture.stop()
            try Task.checkCancellation()
            guard self.generation == token else { throw CancellationError() }

            self.output.start(mode: mode, target: self.state.configuration.targetLanguage)
            do {
                try await self.capture.start(region: region, onFrame: { [weak self] frame in
                    guard let self, self.generation == token, self.state.isActive else { return }
                    self.frames.submit(frame)
                }, onFailure: { [weak self] error in
                    self?.captureFailed(error, token: token)
                })
                try Task.checkCancellation()
                guard self.generation == token else { throw CancellationError() }
                self.hardwareTask = nil
                self.setPhase(.running)
                // If the user resized while the first stream was starting, apply the
                // latest rectangle through the same serialized restart path.
                if self.state.configuration.scope == .selectedRegion, self.selectedRegion != region {
                    _ = self.launchCapture(reconfiguring: true)
                }
            } catch {
                if self.generation == token {
                    self.frames.reset()
                    self.output.stop()
                    await self.capture.stop()
                    if self.generation == token {
                        self.hardwareTask = nil
                        self.setPhase(.idle)
                        if !(error is CancellationError) { self.errors.send(error) }
                    }
                }
                throw error
            }
        }
        hardwareTask = operation
        return operation
    }

    private func captureFailed(_ error: Error, token: Int) {
        guard generation == token, state.isActive else { return }
        // Stop invalidates the token before awaiting hardware cleanup.
        Task { @MainActor [weak self] in
            guard let self, self.generation == token, self.state.isActive else { return }
            await self.stop()
            self.errors.send(error)
        }
    }
}
