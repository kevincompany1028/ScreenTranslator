# ScreenTranslator — Extensible Architecture

This is a refactored copy of the supplied ScreenTranslator project. It keeps the original Xcode project/scheme, bundle identifier, signing settings, resources, localization catalog, local Ollama model, OCR algorithms, overlay layout and subtitle behavior. The archive does not include the original Git history, Xcode user data, Finder metadata or build output.

## Source layout

```text
ScreenTranslator/
├── AppDelegate.swift
├── Composition/
│   └── AppComposition.swift
├── Domain/
│   ├── CaptureModels.swift
│   ├── ServiceContracts.swift
│   ├── TranslationConfiguration.swift
│   ├── TranslationMode.swift
│   ├── TranslationTarget.swift
│   ├── TranslationSessionState.swift
│   └── TranslationSessionControlling.swift
├── Application/
│   ├── TranslationSessionController.swift
│   ├── OCRFrameProcessor.swift
│   ├── TranslationPipeline.swift
│   ├── TranslationOutputPipeline.swift
│   ├── SubtitleInputAssembler.swift
│   └── LatencyMetrics.swift
├── Services/
│   ├── Capture/
│   ├── OCR/
│   ├── Translation/
│   └── Preferences/
├── Presentation/
│   ├── Menu/
│   ├── Toolbar/
│   ├── Preview/
│   ├── Region/
│   ├── Permissions/
│   ├── Overlay/
│   └── Subtitle/
└── Resources (existing storyboard, asset catalog, Info.plist and String Catalog)
```

The original project uses folder target membership, so the new source folders are inside the existing app/test source roots; no new package or external dependency is required.

## Dependency rules

1. The Domain layer describes stable values and interfaces. It does not import AppKit or depend on concrete UI classes.
2. The Application layer owns the session, frame processing and translation routing. It uses injected service/region/presentation ports rather than presentation-controller singletons.
3. Presentation controllers call `TranslationSessionControlling` and subscribe to state rather than calling one another to update capture status. The toolbar does not know about capture, OCR, or the concrete Ollama provider.
4. Services implement ports. A provider does not know which display mode or input UI is active.
5. `AppComposition` is the only place that assembles the normal production implementations. Changes to provider, OCR service, or control surfaces belong here.
6. A protocol is justified where substitution, testability, or layer separation is useful. The project intentionally does not add a protocol for each concrete view.

All UI/session mutations happen on the main actor. ScreenCaptureKit sample processing is performed on its serial output queue. Vision and Document OCR retain concurrent recognition methods. The OCR processor itself is independent of a preview window.

## Session control

```swift
@MainActor
protocol TranslationSessionControlling: AnyObject {
    var state: TranslationSessionState { get }
    var statePublisher: AnyPublisher<TranslationSessionState, Never> { get }
    var errorPublisher: AnyPublisher<Error, Never> { get }

    func start() async throws
    func stop() async
    @discardableResult func selectRegion() async -> Bool
    func useFullScreen() async
    func setMode(_ mode: TranslationMode) async
    func setTargetLanguage(_ language: TranslationTarget)
    func toggleTranslationDisplay()
}
```

The session stores the selected rectangle and emits value snapshots of the phase, shared configuration and whether a region is present. `CurrentValueSubject` makes the latest state immediately available to a newly attached UI. UI adapters are main-actor subscribers.

### Lifecycle

- **idle → selectingRegion → idle:** selecting a region never starts capture. Cancellation keeps an earlier valid region and restores its border if it was visible.
- **idle → starting → running:** validates scope and region, requests permission, then starts the actual capture stream. Permission denial or startup error returns to idle.
- **running → reconfiguring → running:** resizing an existing region reopens the stream with the latest rectangle. The optional diagnostic preview stays open.
- **starting/running/reconfiguring/selectingRegion → stopping → idle:** cancels obsolete work, invalidates callbacks and waits for capture cleanup. On shutdown the app unregisters the hotkey and stops the session.
- Target language changes do not restart capture. The output pipeline reuses the current OCR results, invalidating translations for the previous target.
- Menu-driven scope/mode changes stop an active session. The toolbar prevents such changes during capture, matching the original interaction.
- Expected permission denial, missing region and cancellation are represented by errors/return values, not duplicate error alerts. Unexpected capture failures are emitted through `errorPublisher`, and the composition root presents them once.

### Asynchronous guarantees and limits

Capture operations are chained: each start, stop or restart waits for the previous hardware task before touching the stream. Generation checks reject frames and failures from older operations. A resize during startup is applied after the initial stream starts. OCR processes one request at a time and keeps the latest pending frame. Reset cancels the request and invalidates its epoch, but native recognition may still run until it returns.

Translation preserves the existing incremental, sequential worker and cache. A slow in-flight model request can still delay subsequent translation; stale results are filtered using IDs, text, and target language. The refactor does not promise lower inference latency or change the underlying model, overlay layout, or OCR accuracy.

## Extension recipes

### 1. Add voice controls (example only)

Add a new presentation controller that receives the existing session interface:

```swift
@MainActor
final class VoiceControlController {
    private let session: any TranslationSessionControlling

    init(session: any TranslationSessionControlling) {
        self.session = session
    }

    func startCommand() async throws {
        // If no rectangle is available, let the user select it before starting.
        guard !session.state.needsRegion else {
            _ = await session.selectRegion()
            return
        }
        try await session.start()
    }

    func stopCommand() async {
        await session.stop()
    }

    func japaneseCommand() {
        session.setTargetLanguage(.japanese)
    }
}
```

Instantiate and retain it in `AppComposition`. The example is not an implemented voice-recognition feature. A voice-recognition service and its permissions would be additional dependencies. No changes to capture, OCR, translation, or the Toolbar are needed to invoke the existing commands.

### 2. Add an AI provider

Implement `TranslationProvider` in a new source file and inject it into `TranslationOutputPipeline` in the composition root. Update the cache version when model/prompt behavior changes. The provider receives recognized text plus the requested target language; frame images stay in the OCR pipeline.

### 3. Add an OCR engine

Implement `OCRService.recognize(_:) -> [RecognizedText]`, preserving global AppKit screen-coordinate bounds. Inject it into `OCRFrameProcessor` at the composition root (or update `AutomaticOCRService` if it belongs in the OS-selection policy). Existing input surfaces and result rendering do not need to know which OCR engine was selected.

### 4. Add a result presentation mode

Register an input strategy (`TranslationInputPreparing`) and a renderer (`OverlayRenderer`) in `AppComposition` as a `TranslationModeHandler`. Add the mode to `TranslationMode` with its localized display name and capture-region requirement. Menu and toolbar mode lists are generated from `allCases`. A genuinely new mode may require additional preference/configuration rules, but it does not require a new hardcoded branch in the session or translation output pipeline.

### 5. Add another control surface

Use `TranslationSessionControlling` to issue commands and subscribe to `statePublisher`. Add a retained instance in the composition root. No existing UI needs to know about it unless you want to add a navigation entry to that UI.

## Deliberate compatibility choices

- Existing UserDefaults keys: `translationMode`, `targetLanguage`, `translationToolbarCaptureScope`. The scope is now shared, rather than toolbar-only. The rectangle is not saved between launches.
- Keep the uploaded shortcut: Command + Shift + Y.
- Keep the five interface languages, ten target languages, localized Start/Stop labels, local endpoint and gemma4:latest model.
- Keep general and subtitle rendering algorithms, subtitle font and frame persistence, region handles and checkbox/move-handle gestures.
- Unlike the previous implementation, no invisible NSWindow is required for OCR when started from the toolbar.
- Start from the menu still shows the diagnostic preview, and closing that preview stops capture. Closing the subtitle window only hides it.
- Separate output receipt from session completion: if a required region is missing, a start action opens selection and returns without starting.
- The original Xcode app and test deployment settings and project format are unchanged.

## Verification

The preparation environment does not contain macOS, Xcode, or a Swift toolchain. Therefore the provided source was structurally checked, but the Swift compiler, tests and the app's live behavior have **not** been run there. Verify in the same Xcode version that opened the uploaded project before merging.

1. Extract the archive into a separate folder and open `ScreenTranslator.xcodeproj`.
2. Check target signing and run **Product → Build** (Cmd+B).
3. Run **Product → Test** (Cmd+U). The existing unit-test coverage was retained (the toolbar configuration tests were renamed to test the shared domain configuration, the coordinate mapping test now uses ScreenGeometry, and two stale overlay tests were updated for the uploaded top-left geometry and font fitting behavior). New tests use fakes and do not require Ollama or real screen capture:
   - `TranslationSessionControllerTests`: states, live language, selection cancellation, subtitle region requirement, denied access, interrupted startup, region resize/obsolete frames, failure and mode change.
   - `SessionPreferencesTests`: legacy key compatibility.
   - `OCRFrameProcessorTests`: one-in-flight OCR, duplicate frames and rejecting reset results without a preview.
   - `TranslationOutputPipelineTests`: renderer mode routing and reset/late result isolation.
4. Manual acceptance checks (with local Ollama running):
   - Launch the menu and check all five UI languages. Ensure the shortcut opens and closes the toolbar.
   - Click Selected Region: selection opens immediately; complete or press Esc, and toolbar returns. Select again to replace a region; verify previous selection is kept on cancel.
   - Start General Mode in both full screen and selected region; confirm translations, checkbox, move handles, and top-left-overlay behavior remain as before.
   - Change the target language from toolbar and menu while capture runs; confirm results refresh without a capture restart.
   - Resize a selected region while translating; stop during startup, then start again; verify no old stream or late overlay remains.
   - Choose Subtitle Mode without a region; select it, press Start, move/resize the subtitle panel and adjust the font. Close/reopen via Toggle Translation Overlay. Confirm rapid subtitle changes discard old results.
   - Use menu Start Capture and close the preview to stop. Toolbar Start must work without a hidden or visible preview window.
   - Deny/re-grant recording permission; check the toolbar returns after denial. Quit during an active session and check hotkey/capture cleanup.
   - Restart: verify mode, scope, language and subtitle appearance settings persist. A saved selected-region scope needs a new rectangle.
5. Merge only after reviewing the diff and passing macOS checks. The archive is a complete project copy; it is not a commit or a modification of the user's remote Git repository. Keep your original `.git` directory and history.
