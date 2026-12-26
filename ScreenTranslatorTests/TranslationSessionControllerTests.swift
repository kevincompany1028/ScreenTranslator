import XCTest
import Combine
import CoreGraphics
@testable import ScreenTranslator

@MainActor
final class TranslationSessionControllerTests: XCTestCase {
    private final class FakeCapture: CaptureService {
        var startRegions: [CaptureRegion?] = []
        var isRunning = false
        var stopCalls = 0
        var pauseNextStart = false
        var pending: CheckedContinuation<Void, Never>?
        var failure: Error?
        var callbacks: [@MainActor (CapturedFrame) -> Void] = []
        var failureCallback: (@MainActor (Error) -> Void)?

        func start(region: CaptureRegion?, onFrame: @escaping @MainActor (CapturedFrame) -> Void,
                   onFailure: @escaping @MainActor (Error) -> Void) async throws {
            startRegions.append(region)
            callbacks.append(onFrame)
            failureCallback = onFailure
            if pauseNextStart {
                pauseNextStart = false
                await withCheckedContinuation { pending = $0 }
            }
            if let failure { throw failure }
            // Deliberately non-cooperative: simulate a stream that starts even after
            // its task was cancelled. The session must still stop it.
            isRunning = true
        }

        func stop() async { stopCalls += 1; isRunning = false }

        func releaseStart() {
            let continuation = pending
            pending = nil
            continuation?.resume()
        }
    }

    private final class FakeFrames: FrameProcessing {
        var onResults: (([RecognizedText]) -> Void)?
        var submitted = 0
        var resets = 0
        func submit(_ frame: CapturedFrame) { submitted += 1 }
        func reset() { resets += 1 }
    }

    private final class FakeOutput: TranslationOutputProcessing {
        var starts: [(TranslationMode, TranslationTarget)] = []
        var modeSwitches: [TranslationMode] = []
        var targets: [TranslationTarget] = []
        var submissions: [[RecognizedText]] = []
        var stopped = 0
        var toggles = 0
        func start(mode: TranslationMode, target: TranslationTarget) { starts.append((mode, target)) }
        func switchMode(_ mode: TranslationMode) { modeSwitches.append(mode) }
        func submit(_ items: [RecognizedText]) { submissions.append(items) }
        func setTargetLanguage(_ language: TranslationTarget) { targets.append(language) }
        func toggle() { toggles += 1 }
        func stop() { stopped += 1 }
    }

    private final class FakeSelector: RegionSelecting {
        var next: CaptureRegion?
        var selections = 0
        var pauseNextSelection = false
        var pending: CheckedContinuation<CaptureRegion?, Never>?

        func select() async -> CaptureRegion? {
            selections += 1
            if pauseNextSelection {
                pauseNextSelection = false
                return await withCheckedContinuation { pending = $0 }
            }
            return next
        }

        func finish(_ region: CaptureRegion?) {
            let continuation = pending
            pending = nil
            continuation?.resume(returning: region)
        }

        func cancel() { finish(nil) }
    }

    private final class FakeBorder: RegionBorderDisplaying {
        var isVisible = false
        var onResize: ((CaptureRegion) -> Void)?
        func show(_ region: CaptureRegion, onResize: @escaping (CaptureRegion) -> Void) {
            isVisible = true
            self.onResize = onResize
        }
        func hide() { isVisible = false; onResize = nil }
    }

    private final class FakePermission: ScreenCaptureAuthorizing {
        var granted = true
        func authorizeCapture() -> Bool { granted }
    }

    private final class FakePreferences: SessionPreferences {
        var configuration: TranslationConfiguration
        init(_ configuration: TranslationConfiguration) { self.configuration = configuration }
        func load() -> TranslationConfiguration { configuration }
        func save(_ configuration: TranslationConfiguration) { self.configuration = configuration }
    }

    private struct Fixture {
        let session: TranslationSessionController
        let capture: FakeCapture
        let frames: FakeFrames
        let output: FakeOutput
        let selector: FakeSelector
        let border: FakeBorder
        let permission: FakePermission
        let preferences: FakePreferences
    }

    private func makeFixture(scope: TranslationConfiguration.CaptureScope = .fullScreen,
                             validateStart: @escaping () throws -> Void = {}) -> Fixture {
        let capture = FakeCapture()
        let frames = FakeFrames()
        let output = FakeOutput()
        let selector = FakeSelector()
        let border = FakeBorder()
        let permission = FakePermission()
        let preferences = FakePreferences(TranslationConfiguration(scope: scope, mode: .general, targetLanguage: .english))
        let session = TranslationSessionController(
            capture: capture, frames: frames, output: output, regionSelector: selector,
            border: border, permission: permission, preferences: preferences, validateStart: validateStart
        )
        return Fixture(session: session, capture: capture, frames: frames, output: output,
                       selector: selector, border: border, permission: permission, preferences: preferences)
    }

    private func region(x: CGFloat = 10) -> CaptureRegion {
        CaptureRegion(displayID: 1, rect: CGRect(x: x, y: 10, width: 100, height: 50),
                      screenFrame: CGRect(x: 0, y: 0, width: 800, height: 600))
    }

    private func frame() -> CapturedFrame {
        let context = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8,
                                bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return CapturedFrame(image: context.makeImage()!, displayID: 1)
    }

    /// Await real transition conditions instead of assuming a particular task scheduling order.
    private func waitFor(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<1000 {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("Timed out waiting for session transition")
        return false
    }

    func testStartRequiresVerifiedModelWhenValidationIsInjected() async {
        let f = makeFixture(validateStart: { throw ModelSelectionError.selectionRequired })
        var errors = 0
        let observation = f.session.errorPublisher.sink { _ in errors += 1 }
        do {
            try await f.session.start()
            XCTFail("Expected missing-model error")
        } catch ModelSelectionError.selectionRequired {
            XCTAssertEqual(f.session.state.phase, .idle)
            XCTAssertTrue(f.capture.startRegions.isEmpty)
            XCTAssertEqual(errors, 1)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        withExtendedLifetime(observation) {}
    }

    func testSharedStateAndLiveLanguageChangeDoNotRestartCapture() async throws {
        let f = makeFixture()
        var phases: [TranslationSessionState.Phase] = []
        let observation = f.session.statePublisher.sink { phases.append($0.phase) }
        try await f.session.start()
        XCTAssertEqual(f.session.state.phase, .running)
        XCTAssertTrue(f.capture.isRunning)
        f.session.setTargetLanguage(.japanese)
        XCTAssertEqual(f.session.state.configuration.targetLanguage, .japanese)
        XCTAssertEqual(f.preferences.configuration.targetLanguage, .japanese)
        XCTAssertEqual(f.capture.startRegions.count, 1)
        XCTAssertEqual(f.output.targets, [.japanese])
        f.session.toggleTranslationDisplay()
        XCTAssertEqual(f.output.toggles, 1)
        await f.session.stop()
        XCTAssertFalse(f.capture.isRunning)
        XCTAssertEqual(f.session.state.phase, .idle)
        XCTAssertTrue(phases.contains(.starting))
        XCTAssertTrue(phases.contains(.running))
        XCTAssertTrue(phases.contains(.stopping))
        withExtendedLifetime(observation) {}
    }

    func testSelectedRegionIsChosenBeforeStartAndReused() async throws {
        let f = makeFixture()
        let chosen = region()
        f.selector.next = chosen
        let selected = await f.session.selectRegion()
        XCTAssertTrue(selected)
        XCTAssertTrue(f.session.state.hasSelectedRegion)
        XCTAssertTrue(f.border.isVisible)
        XCTAssertEqual(f.session.state.configuration.scope, .selectedRegion)
        XCTAssertTrue(f.capture.startRegions.isEmpty)
        try await f.session.start()
        XCTAssertEqual(f.capture.startRegions, [chosen])
        XCTAssertEqual(f.selector.selections, 1)
        await f.session.stop()
    }

    func testMoveBeforeStartCapturesAdjustedRegionWithoutStartingEarly() async throws {
        let f = makeFixture()
        let chosen = region()
        f.selector.next = chosen
        _ = await f.session.selectRegion()

        let moved = chosen.moved(by: CGPoint(x: 50, y: 20))
        f.border.onResize?(moved)
        XCTAssertEqual(f.session.state.phase, .idle)
        XCTAssertTrue(f.capture.startRegions.isEmpty)

        try await f.session.start()
        XCTAssertEqual(f.capture.startRegions, [moved])
        await f.session.stop()
    }

    func testCancellationPreservesEarlierRegion() async throws {
        let f = makeFixture()
        f.selector.next = region()
        _ = await f.session.selectRegion()
        f.selector.next = nil
        let result = await f.session.selectRegion()
        XCTAssertFalse(result)
        XCTAssertTrue(f.session.state.hasSelectedRegion)
        XCTAssertTrue(f.border.isVisible)
        try await f.session.start()
        XCTAssertEqual(f.capture.startRegions, [region()])
        await f.session.stop()
    }

    func testSubtitleRequiresRegionAndFullScreenReturnsToGeneral() async throws {
        let f = makeFixture()
        await f.session.setMode(.subtitle)
        XCTAssertTrue(f.session.state.needsRegion)
        do {
            try await f.session.start()
            XCTFail("Subtitle capture must not start without a region")
        } catch TranslationSessionError.regionRequired {} catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertTrue(f.capture.startRegions.isEmpty)
        await f.session.useFullScreen()
        XCTAssertEqual(f.session.state.configuration.scope, .fullScreen)
        XCTAssertEqual(f.session.state.configuration.mode, .general)
        try await f.session.start()
        await f.session.stop()
    }

    func testPermissionDenialLeavesSessionIdle() async {
        let f = makeFixture()
        f.permission.granted = false
        do {
            try await f.session.start()
            XCTFail("Expected permission denial")
        } catch TranslationSessionError.permissionDenied {} catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(f.session.state.phase, .idle)
        XCTAssertTrue(f.capture.startRegions.isEmpty)
    }

    func testStopWhileStartIsSuspendedPreventsLateRunningState() async throws {
        let f = makeFixture()
        f.capture.pauseNextStart = true
        let start = Task { try await f.session.start() }
        guard await waitFor({ f.capture.pending != nil }) else {
            f.capture.releaseStart()
            start.cancel()
            return
        }
        let stop = Task { await f.session.stop() }
        let stopping = await waitFor { f.session.state.phase == .stopping }
        f.capture.releaseStart()
        _ = await start.result
        await stop.value
        XCTAssertTrue(stopping)
        XCTAssertEqual(f.session.state.phase, .idle)
        XCTAssertFalse(f.capture.isRunning)
        try await f.session.start()
        XCTAssertTrue(f.capture.isRunning)
        await f.session.stop()
    }

    func testResizeRestartsAndDropsCallbacksFromOldStream() async throws {
        let f = makeFixture()
        f.selector.next = region()
        _ = await f.session.selectRegion()
        try await f.session.start()
        let oldCallback = f.capture.callbacks[0]
        let adjusted = region(x: 40)
        f.border.onResize?(adjusted)
        let restarted = await waitFor { f.session.state.phase == .running && f.capture.startRegions.count == 2 }
        XCTAssertTrue(restarted)
        XCTAssertEqual(f.capture.startRegions.compactMap { $0 }.last, adjusted)
        oldCallback(frame())
        XCTAssertEqual(f.frames.submitted, 0)
        if let latest = f.capture.callbacks.last {
            latest(frame())
            XCTAssertEqual(f.frames.submitted, 1)
        }
        await f.session.stop()
    }

    func testCaptureFailureIsPublishedAndReturnsToIdle() async {
        let f = makeFixture()
        f.capture.failure = NSError(domain: "TestCapture", code: 1)
        var failures = 0
        let observation = f.session.errorPublisher.sink { _ in failures += 1 }
        do {
            try await f.session.start()
            XCTFail("Expected failure")
        } catch {}
        XCTAssertEqual(f.session.state.phase, .idle)
        XCTAssertEqual(failures, 1)
        XCTAssertFalse(f.capture.isRunning)
        withExtendedLifetime(observation) {}
    }

    func testLiveModeSwitchInSameRegionDoesNotRestartCaptureOrOCR() async throws {
        let f = makeFixture()
        let chosen = region()
        f.selector.next = chosen
        _ = await f.session.selectRegion()
        try await f.session.start()
        let initialStops = f.capture.stopCalls
        let initialFrameResets = f.frames.resets
        let initialOutputStops = f.output.stopped

        await f.session.setMode(.subtitle)
        XCTAssertEqual(f.session.state.phase, .running)
        XCTAssertEqual(f.session.state.configuration.mode, .subtitle)
        XCTAssertEqual(f.preferences.configuration.mode, .subtitle)

        await f.session.setMode(.general)
        XCTAssertEqual(f.session.state.phase, .running)
        XCTAssertTrue(f.capture.isRunning)
        XCTAssertEqual(f.session.state.configuration.mode, .general)
        XCTAssertEqual(f.session.state.configuration.scope, .selectedRegion)
        XCTAssertEqual(f.capture.startRegions, [chosen])
        XCTAssertEqual(f.capture.stopCalls, initialStops)
        XCTAssertEqual(f.frames.resets, initialFrameResets)
        XCTAssertEqual(f.output.stopped, initialOutputStops)
        XCTAssertEqual(f.output.modeSwitches, [.subtitle, .general])
        XCTAssertEqual(f.output.starts.count, 1)
        XCTAssertEqual(f.selector.selections, 1)
        await f.session.stop()
    }

    func testFullscreenToSubtitleWithRegionRestartsAutomatically() async throws {
        let f = makeFixture()
        try await f.session.start()
        let chosen = region()
        f.selector.next = chosen
        var phases: [TranslationSessionState.Phase] = []
        let observation = f.session.statePublisher.sink { phases.append($0.phase) }
        let oldCallback = f.capture.callbacks[0]

        await f.session.setMode(.subtitle)

        XCTAssertTrue(f.capture.isRunning)
        XCTAssertEqual(f.session.state.phase, .running)
        XCTAssertEqual(f.session.state.configuration.mode, .subtitle)
        XCTAssertEqual(f.session.state.configuration.scope, .selectedRegion)
        XCTAssertTrue(f.session.state.hasSelectedRegion)
        XCTAssertEqual(f.capture.startRegions, [nil, chosen])
        XCTAssertEqual(f.output.starts.map { $0.0 }, [.general, .subtitle])
        XCTAssertTrue(f.output.modeSwitches.isEmpty)
        XCTAssertTrue(phases.contains(.selectingRegionWhileRunning))
        XCTAssertTrue(phases.contains(.reconfiguring))
        XCTAssertFalse(phases.contains(.idle))
        oldCallback(frame())
        XCTAssertEqual(f.frames.submitted, 0)
        await f.session.stop()
        withExtendedLifetime(observation) {}
    }

    func testCancelFullscreenToSubtitleLeavesOriginalStreamRunning() async throws {
        let f = makeFixture()
        try await f.session.start()
        let initialStops = f.capture.stopCalls
        f.selector.next = nil

        await f.session.setMode(.subtitle)

        XCTAssertTrue(f.capture.isRunning)
        XCTAssertEqual(f.session.state.phase, .running)
        XCTAssertEqual(f.session.state.configuration.mode, .general)
        XCTAssertEqual(f.session.state.configuration.scope, .fullScreen)
        XCTAssertEqual(f.preferences.configuration.mode, .general)
        XCTAssertFalse(f.session.state.hasSelectedRegion)
        XCTAssertEqual(f.capture.startRegions.count, 1)
        XCTAssertEqual(f.capture.stopCalls, initialStops)
        XCTAssertTrue(f.output.modeSwitches.isEmpty)
        await f.session.stop()
    }

    func testStopDuringLiveRegionSelectionCancelsWithoutRestarting() async throws {
        let f = makeFixture()
        try await f.session.start()
        f.selector.pauseNextSelection = true
        let change = Task { await f.session.setMode(.subtitle) }
        guard await waitFor({ f.selector.pending != nil }) else {
            f.selector.cancel()
            change.cancel()
            return
        }

        XCTAssertEqual(f.session.state.phase, .selectingRegionWhileRunning)
        XCTAssertTrue(f.session.state.isActive)
        XCTAssertTrue(f.capture.isRunning)
        await f.session.stop()
        await change.value

        XCTAssertFalse(f.capture.isRunning)
        XCTAssertEqual(f.session.state.phase, .idle)
        XCTAssertEqual(f.session.state.configuration.mode, .general)
        XCTAssertEqual(f.capture.startRegions.count, 1)
        XCTAssertTrue(f.output.modeSwitches.isEmpty)
    }
}
