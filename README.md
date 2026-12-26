# ScreenTranslator

A system-wide screen translator for macOS powered by local AI models.

ScreenTranslator recognizes text displayed on your screen, translates it through a user-selectable local Ollama model, and displays translated text directly over the desktop or in a dedicated, resizable subtitle window. It works at the screen-capture level rather than relying on browser extensions or application-specific integrations.

## Features

- **Quick-access toolbar:** Open the floating translation toolbar with Command + Shift + Y or the menu bar. Choose the capture region, mode, and target language, then Start or Stop. The toolbar stays visible until you close it.
- **System-wide translation:** Translate visible text in websites, documents, and desktop applications.
- **Full-screen and region capture:** Capture the main display or immediately create a movable, resizable translation frame without dimming the screen.
- **On-device OCR:** Use Apple Vision to recognize text and its screen coordinates. On macOS 26 or later, document OCR also groups related text into paragraphs.
- **Local AI translation:** Use a selected Ollama model without requiring a cloud translation API key. Prefer `gemma4:latest` when installed and verified.
- **Automatic Ollama model discovery:** Detect locally installed text-generation models, display them in the **Translation Model** menu, and refresh the list on demand.
- **Live model switching:** Change models during translation without stopping screen capture or OCR, and retranslate the latest recognized text using a model-specific cache.
- **Incremental updates:** Skip identical frames, track recognized text across frames, reuse cached translations, and prioritize newly changed text.
- **Language detection:** Skip text confidently identified as already being in the selected target language.
- **General Mode:** Display translation overlays near the original text, automatically fit font sizes, and allow individual translations to be hidden, restored, or repositioned.
- **Subtitle Mode:** Translate subtitles from videos, live streams, and online courses in a selected screen region. Display translations in an independent floating window with a stable position, user-adjustable size and font, automatic word wrapping, and vertical scrolling.
- **Subtitle-aware translation:** Combine text blocks in the selected region in reading order, translate multi-line subtitles as a single input, and avoid displaying translation results from outdated subtitles.
- **Localized interface:** Automatically select the menu bar and permission alert language based on macOS language preferences or the app-specific language setting.
- **Latency monitoring:** Inspect screen-change-to-OCR latency and individual translation durations from the menu bar.

## Supported interface languages

- English (`en`)
- Traditional Chinese (`zh-Hant`)
- Simplified Chinese (`zh-Hans`)
- Japanese (`ja`)
- Korean (`ko`)

The menu bar (including the model selector and model status messages), translation toolbar, screen recording permission alerts, subtitle window title, and subtitle font-control tooltips are localized using Apple’s String Catalog (`Localizable.xcstrings`). The interface follows macOS language preferences or the app-specific language setting, with English as the default fallback. Restart ScreenTranslator after changing the app language.

The interface language is independent of the translation target language.

## Supported target languages

Traditional Chinese (default), Simplified Chinese, English, Japanese, Korean, Spanish, French, German, Portuguese, and Italian.

Actual recognition and translation quality depend on Apple Vision and the selected AI model.

## Getting started

### Requirements

- A Mac running macOS 26 or later.
- A recent Xcode and Swift toolchain supporting the concurrency features used in the source code, including `@concurrent`.
- [Ollama](https://ollama.com/) installed and running locally, with at least one compatible text-generation model downloaded.
- Sufficient memory and computing resources for the selected model.

**OCR compatibility:**

- **macOS 26+:** Automatically uses `DocumentOCRService` for document text recognition and paragraph grouping.
- **Earlier macOS versions:** The source automatically falls back to `VisionOCRService` for standard text recognition, provided the app can run on that OS version. Compatibility with earlier macOS versions has not been verified.

### 1. Set up Ollama

Install Ollama and download a text-generation model. For example, install the preferred first-run model:

```bash
ollama pull gemma4:latest
```

Make sure Ollama is running. If it is not already running, start it with:

```bash
ollama serve
```

Check the installed models and local service:

```bash
ollama list
curl http://127.0.0.1:11434/api/tags
```

You may install other Ollama-compatible text-generation models instead. ScreenTranslator discovers compatible candidates on launch; changing models no longer requires editing Swift source or rebuilding the app.

### 2. Build the application

Open `ScreenTranslator.xcodeproj` in Xcode, select the ScreenTranslator target, configure signing if necessary, and run the application.

### 3. Grant screen recording permission

Allow ScreenTranslator to capture the screen in **System Settings → Privacy & Security → Screen Recording** (the label may vary by macOS version). Restart the app if required.

### 4. Start translating

The app runs in the menu bar. Menu labels are localized automatically; the instructions below use English labels for consistency.

Open **Translation Model** and make sure a model is selected before starting capture. The check mark identifies the current selection. If a newly installed model is missing, choose **Translation Model → Refresh Models**. See [Model configuration](#model-configuration) for discovery, selection, live switching, and troubleshooting.

| Menu item | Action |
| --- | --- |
| Open Translation Toolbar… | Open or bring the quick-access toolbar to the front (Command + Shift + Y) |
| Select Translation Region… | Create a movable, resizable region on the main display |
| Use Full Screen | Use the full main display in General Mode |
| Start Capture | Start screen capture and translation |
| Stop Capture | Stop capture |
| Target Language | Choose the target language |
| Translation Mode → General Mode / Subtitle Mode | Select the translation display mode; switch modes while translating |
| Translation Model → installed model | Choose a discovered local Ollama model, including during translation |
| Translation Model → Refresh Models | Reload the installed model list and retry the selected model |
| Toggle Translation Overlay | Show or hide general-mode overlays or the subtitle translation window |
| Recheck Permissions | Check screen recording permission again |
| Open Screen Recording Settings | Open the relevant system settings |
| Quit ScreenTranslator | Quit the application |

Starting from **Start Capture** in the menu opens the optional diagnostic capture preview; closing that preview stops capture. Starting from the toolbar runs the same translation session without creating a preview window.

### Quick-access toolbar

1. Press **Command + Shift + Y**, or select **Open Translation Toolbar…** in the menu.
2. Choose **Full Screen** or **Selected Region**. Clicking **Selected Region** immediately displays a centered blue capture frame without dimming the screen. Drag its four-way arrow handle to move the frame, and drag its edges or corners to resize it.
3. Choose **General Mode** or **Subtitle Mode**. Subtitle Mode requires a selected region. If you select it in the toolbar without an existing region, the frame is created immediately.
4. In the menu bar, select your preferred **Translation Model** if one is not already selected. Choose the **Target Language**, then press **Start** on the toolbar. If a required region is missing, the first Start creates the region; adjust it and press Start again.
5. The toolbar stays visible. Change the translation mode or target language directly while translating, select another model from the menu bar, or press **Stop**. The **X** button hides the toolbar without stopping translation; open it again with the shortcut or menu.

Scope, mode, target language, and the selected model are remembered between launches. The capture rectangle itself is not persisted, so a saved region scope requires a new rectangle after relaunch. The default capture scope is Selected Region. Re-selecting a region creates a new centered frame. The frame can also be moved or resized during capture; the capture region is updated when the mouse button is released, rather than on every drag event. Closing the blue region border hides its handles but does not clear the selected capture region.

The toolbar's capture-scope controls are disabled during an active session; explicitly changing the capture scope through the menu stops the current session. General/Subtitle Mode can be switched live, and changing the target language or model does not require restarting screen capture. Switching from full-screen General Mode to Subtitle Mode creates a selected region and reconfigures capture automatically.

The current shortcut is defined in `ScreenTranslator/Presentation/Toolbar/GlobalShortcutManager.swift`. Update the key code, modifier flags, and displayed shortcut together.

## Translation modes

ScreenTranslator offers two display modes that share the same screen capture, OCR, and local AI translation pipeline. The selected mode is remembered between launches.

| Feature | General Mode | Subtitle Mode |
| --- | --- | --- |
| Typical use | Websites, documents, and desktop applications | Videos, live streams, and online courses |
| Capture area | Full main display or selected region | Selected subtitle region (required) |
| Translation input | Individual recognized text blocks | Recognized subtitle blocks combined into one input |
| Output | Text overlays positioned relative to the recognized text | Independent, movable, resizable floating window |
| Font size | Automatically fitted to the available text area | User-controlled (24 pt by default; 12–72 pt range) |
| Content updates | Overlay layout follows recognized text | Window geometry and selected font size remain unchanged as subtitles update |

### General Mode

1. Open the ScreenTranslator menu in the macOS menu bar.
2. Choose **Translation Mode → General Mode**.
3. Choose the desired **Target Language** and select a model under **Translation Model**.
4. Select **Use Full Screen**, or choose **Select Translation Region…** and move or resize the capture frame to cover the desired text.
5. Select **Start Capture**, or **Start** on the toolbar.
6. Hover over an individual translation's checkbox to toggle its visibility. Hover over its move handle to activate repositioning, then move the pointer; holding still ends the move.
7. To switch AI models while translating, choose a different model under **Translation Model**.
8. Select **Stop Capture**, or **Stop** on the toolbar, when finished.

### Subtitle Mode

Subtitle Mode separates the input region (the original subtitles on the screen) from the output window (the translated subtitles). This avoids changing the window's position or font size whenever subtitle length changes.

1. Open a video that displays visible source-language subtitles.
2. In the ScreenTranslator menu, choose **Translation Mode → Subtitle Mode**.
3. Choose the desired **Target Language** and select a model under **Translation Model**.
4. Select **Select Translation Region…**, then move and resize the capture frame around the original subtitle area, leaving enough space for multiple lines. Avoid unrelated on-screen text.
5. Select **Start Capture** (or **Start** on the toolbar). If no region has been selected, the app creates the region frame first; adjust it, then start capture again.
6. A separate **Subtitle Translation** window opens. Move it wherever you prefer, for example beneath or beside the video, and resize it to fit your viewing setup.
7. Use **A−** or **A+** in the subtitle window to decrease or increase the font size in 2 pt steps. The font size stays fixed between subtitle updates. Long translations wrap automatically; if they do not fit vertically, scroll within the window or resize it.
8. Select **Toggle Translation Overlay** to hide or restore the subtitle window without stopping capture. Closing the subtitle translation window also hides it without stopping capture.
9. Select **Stop Capture** to stop translation and close the output window.

The subtitle window is a floating panel, configured to remain visible when switching apps and to work across desktop Spaces, including full-screen auxiliary window behavior. Its last position, size, and selected font size are saved for future sessions. Full-screen and multi-display window behavior may vary by macOS setup.

Switch between **General Mode** and **Subtitle Mode** while capture is running; it is not necessary to stop and start manually. If the existing selected region can be reused, the capture stream and OCR remain active. Switching from full-screen General Mode to Subtitle Mode creates a centered region and automatically reconfigures capture. Model selection is independent of the translation mode. Changing models during Subtitle Mode keeps the subtitle output window's position, size, and font settings unchanged.

**Tip:** Subtitle Mode uses OCR on subtitles already rendered on screen. It does not transcribe video audio or download subtitle tracks. Keep the selected capture region aligned with the source subtitles, and use a sufficiently fast local model to keep up with changing text.

## Architecture

ScreenTranslator uses a protocol-oriented, dependency-injected architecture. The menu, toolbar, global shortcut, and optional preview are presentation adapters. The application layer controls the capture lifecycle, manages shared state, and routes OCR results without referencing those concrete UI classes. Model discovery and selection are separate from the capture session; the composition root replaces the translation provider when the selected model changes.

```mermaid
flowchart TD
    R[AppComposition] -. injects .-> M[MenuBarController]
    R -. injects .-> T[TranslationToolbarController]
    R -. registers .-> H[GlobalShortcutManager]
    R -. injects .-> MM[ModelMenuController]
    M --> MM
    MM --> MI[ModelSelecting]
    MI --> MS[ModelSelectionStore]
    MS --> MC[ModelCatalogService]
    MC --> OM[OllamaModelCatalogService]
    MS --> MP[ModelSelectionPreferences]
    OM --> API[Local Ollama API]
    MS -. selection changed .-> R
    R -. replaces provider .-> P[TranslationOutputPipeline]
    H --> T
    M --> I[TranslationSessionControlling]
    T --> I
    I --> S[TranslationSessionController]
    S -. published state .-> M
    S -. published state .-> T
    S --> C[CaptureService]
    S --> F[OCRFrameProcessor]
    C -- frames --> F
    F --> O{OCRService}
    O -->|macOS 26+| D[DocumentOCRService]
    O -->|Earlier macOS| V[VisionOCRService]
    F --> P
    F -. preview snapshots .-> W[CapturePreviewController]
    P --> G[TranslationCoordinator]
    G <--> A[TranslationCache]
    A <--> L[TranslationProvider]
    L --> API
    P --> X[Registered mode handlers]
    X --> E[General overlay]
    X --> B[Subtitle window]
```

| Directory / component | Responsibility |
| --- | --- |
| `AppDelegate.swift` and `Composition/AppComposition.swift` | App lifecycle and dependency composition; choose OCR, input strategies, renderers, UI adapters, and inject or replace the model provider |
| `Domain/` | Shared state, capture models, model catalog and selection interfaces (`TranslationModel.swift`), service contracts, translation configuration and session interface |
| `Application/TranslationSessionController.swift` | Single source of session state; model readiness and permission checks, region selection, mode/language changes, serialized start/stop/restart, and error publication |
| `Application/ModelSelectionStore.swift` | Independent model selection state, startup discovery, refresh, preference restoration, and readiness validation |
| `Application/OCRFrameProcessor.swift` | Duplicate-frame detection, OCR scheduling, tracking, obsolete result rejection and optional preview snapshots |
| `Application/TranslationOutputPipeline.swift` | Registered input/output strategies, live provider replacement, latest OCR input, translation status, and visibility control |
| `Application/TranslationPipeline.swift` | Translation coordination, model-specific caching, pending-request cancellation, and stale-result rejection |
| `Application/SubtitleInputAssembler.swift` | Combine subtitle OCR blocks, normalize whitespace and maintain subtitle identity |
| `Application/LatencyMetrics.swift` | Observable latency measurements |
| `Services/Capture/` | ScreenCaptureKit adapter and display geometry |
| `Services/OCR/` | Automatic OCR selection, Vision/Document OCR, frame gates and text tracking |
| `Services/Translation/` | Source-language matching, Ollama model catalog discovery (`OllamaModelCatalogService.swift`), and request provider (`OllamaTranslationProvider.swift`) |
| `Services/Preferences/` | UserDefaults persistence for session settings and the selected model (`UserDefaultsModelSelectionPreferences.swift`) |
| `Presentation/` | Menu, toolbar, global hotkey, optional preview, region selection/border, permission alerts, general overlay and subtitle window |
| `Presentation/Menu/ModelMenuController.swift` | Independent localized model submenu, selection check mark, model metadata tooltips, refresh, and inference status |
| `Localizable.xcstrings` | Localized interface strings, including model selection, discovery, and error/status messages |

A session has an explicit phase (idle, selecting region, starting, running, reconfiguring or stopping). Capture operations wait for earlier operations to finish; generation tokens prevent callbacks from obsolete capture streams from reaching the new session. OCR runs independently of the preview window. A canceled OCR request may still finish, but its result is rejected before updating text tracking or translation.

In Subtitle Mode, a new subtitle ID is assigned when the normalized source text changes. Repeated OCR results with the same text retain their identity, while empty OCR results clear the current subtitle. The shared translation coordinator checks whether the translated input is still current before rendering its result. The subtitle renderer updates only the content of the existing output window; it does not recompute the window frame or font size.

See [ARCHITECTURE.md](ARCHITECTURE.md) for dependency rules, extension examples and the migration verification checklist.

## Model configuration

ScreenTranslator discovers local Ollama models and lets users select and switch them directly from the menu bar. Both General Mode and Subtitle Mode use the selected model. No source-code change, API key, or application rebuild is required to choose another installed model.

### 1. Install and discover models

Install a preferred text-generation model using Ollama. For example, to try a different local model:

```bash
ollama pull qwen3:8b
ollama list
```

Use the exact name and tag shown by `ollama list`. The example alternative model has not been tested with this project.

ScreenTranslator automatically scans the local Ollama server at startup:

- `GET /api/tags` lists installed models and their metadata.
- `POST /api/show` inspects each candidate's capabilities and model details.
- Only models advertising the `completion` capability are included. Embedding-only models and recognizable cloud/remote models are excluded.
- Discovery reads metadata rather than downloading models, loading them into memory, or running test translations. A model whose capabilities cannot be verified is skipped.

The model names in the menu come from your installation. The candidate list is **not** a guarantee of translation accuracy, support for every target language, or sufficient performance on your Mac.

### 2. Select a model

1. Open the ScreenTranslator status-bar menu.
2. Open **Translation Model**.
3. Choose an installed model. The check mark indicates the active selection. Where available, hovering over a model shows its parameter size, quantization level, and file size.
4. Choose the desired capture region, mode, and target language, then start translation.

ScreenTranslator remembers the selected model name and restores it on the next successful discovery if it is still available. On first use, it prefers verified `gemma4:latest` if installed, otherwise it selects the sole verified candidate when there is only one. If multiple other candidates exist, choose a model manually.

### 3. Switch models during translation

1. Keep the current translation session running.
2. In the menu bar, open **Translation Model** and select a different model.
3. Wait for the new model to load or generate its first translation. The submenu displays inference status, such as **Waiting for text…**, **Loading or translating with the model…**, **Model ready**, or **Translation failed**.

The app replaces the translation provider and its cache, cancels pending requests where possible, rejects outdated results from the former model, and retranslates the latest recognized text even if the screen has not changed. Screen capture and OCR continue without restarting. In Subtitle Mode, the existing translation window retains its geometry and font size.

Cache identity includes the model name and digest (or available modification metadata), as well as the translation pipeline version. Replacing the model discards its previous cache, so results from another model are not reused. The logical switch is immediate, but the first translation may take longer while Ollama loads the model into memory.

### 4. Refresh models and troubleshoot

After downloading, updating, or removing a model in Ollama, choose **Translation Model → Refresh Models**. Refresh also retries the selected model using the latest OCR text if capture is running.

| Status | What to do |
| --- | --- |
| Loading local models… | Wait for discovery to finish. |
| Ollama unavailable | Start Ollama and select **Refresh Models**. |
| No compatible local models | Download a text-generation model in Ollama, then refresh. |
| Some models could not be inspected. | Verify the models are installed and Ollama supports capability metadata; refresh again. |
| No model selected | Choose a model from **Translation Model** before starting. |
| Waiting for text… | Make sure readable source text is visible in the selected capture area. |
| Loading or translating with the model… | Wait for inference; consider a smaller model if it is too slow or memory-intensive. |
| Translation failed | Select another model, or use **Refresh Models** to retry. |

If a remembered model is removed or can no longer be verified, ScreenTranslator does not silently substitute a different model. It suspends translation if capture is already running; select a valid model or restore the previous one and refresh to resume. Starting a new capture requires a verified selection.

### Developer customization

- **Model discovery and filtering:** `ScreenTranslator/Services/Translation/OllamaModelCatalogService.swift` implements `ModelCatalogService`.
- **Preferred first-run model and restore policy:** `ScreenTranslator/Application/ModelSelectionStore.swift`. Change the preferred model here if you want a different initial selection, rather than hard-coding a request model.
- **Saved selection:** `ScreenTranslator/Services/Preferences/UserDefaultsModelSelectionPreferences.swift` uses the `selectedTranslationModel` preference key.
- **Ollama endpoints and translation prompt:** `ScreenTranslator/Services/Translation/OllamaTranslationProvider.swift` sends requests to `http://127.0.0.1:11434/api/chat` by default; the model catalog service uses the same loopback server.
- **Provider injection and cache version:** `ScreenTranslator/Composition/AppComposition.swift` supplies the selected model name and constructs its cache version. Change the pipeline version if you change the translation prompt or other request behavior. A different inference backend can implement the `TranslationProvider` protocol; a different catalog can implement `ModelCatalogService` without replacing the capture or OCR services.

**Note:** Translation quality, inference speed, and memory consumption vary by model and hardware. The selected model must work with the Ollama `/api/chat` endpoint and the provider's request format. A model can advertise text generation but still produce poor translations, fail to follow the translation prompt, or be too large for practical real-time use.

## Privacy

Screen capture and OCR are performed locally. The Ollama provider sends recognized text (not screen images) to the loopback Ollama endpoint. The app excludes its own windows and the mouse cursor from capture. No cloud translation service or cloud API key is required by the default configuration.

The model catalog filters cloud/remote models using available metadata and recognizable cloud model names. This is a candidate filter, not a guarantee that a locally configured inference server cannot forward requests. For strictly offline translation, disable Ollama's cloud features and use locally hosted models. ScreenTranslator does not change Ollama's configuration or install models automatically. Recognized text and translated results may be retained in the in-memory translation cache.

## Tests

The project includes unit tests for document OCR, translation caching, text tracking, frame comparison, incremental translation, obsolete results, and overlay behavior, as well as a UI test target. `SubtitleInputAssemblerTests.swift` adds tests for stable subtitle identity, changed subtitle identity, reading order, and clearing/resetting subtitle input. The overlay regression assertions were updated to reflect the uploaded project’s existing top-left layout rather than the older right-side layout. The refactor also includes dependency-injected unit tests for shared state, live language changes, region selection/cancellation, permission denial, capture failure, canceled startup, resizing, obsolete callbacks, OCR independence, mode routing, and existing preference keys. Model selection tests in `ModelSelectionTests.swift` cover catalog filtering, model selection and preference restoration, missing or unavailable models, and the selected provider's request body. The extended output/session tests cover translating the latest text after a live switch, rejecting delayed results from a retired model, resuming after a model becomes unavailable, and preventing capture when no valid model is selected. Run tests using **Product → Test** (`⌘U`) in Xcode. The original project and test deployment settings are retained. The exported refactor and model-selection changes were statically checked, but macOS/Xcode compilation, XCTest execution, and live Ollama inference tests were not available in the preparation environment. See ARCHITECTURE.md for manual regression checks.

## Current limitations

- Translation latency and quality depend on model size, hardware, and the amount of recognized text. Translation requests are processed sequentially.
- Model discovery relies on available Ollama capability metadata. It does not benchmark translation quality, language coverage, inference speed, or hardware requirements.
- Switching models while translating can incur model-loading latency. Canceling a client request may not immediately stop inference inside Ollama; obsolete results are discarded.
- Small or low-resolution text may not be recognized reliably.
- In General Mode, translation boxes and their controls may overlap original content or neighboring boxes.
- In Subtitle Mode, a fast-changing subtitle may disappear or be skipped if local inference cannot finish before the next subtitle appears. An in-flight request may still need to finish; results that are no longer current are discarded rather than intentionally displayed with the wrong source subtitle.
- Subtitle Mode currently requires visible original subtitles and a manually selected capture region. It does not perform speech-to-text recognition or automatically track a moving video window.
- The subtitle window currently uses a black, opaque background; background opacity is not configurable.
- Language detection may be unreliable for short or mixed-language text.
- Full-display capture currently defaults to the main display rather than translating all monitors simultaneously.
- Aggregate translation latency is not currently displayed because its measurement can reset as OCR results change.

## Project status

ScreenTranslator is a working prototype under development. Its focus is exploring system-wide, local-AI-powered translation and improving the latency, accuracy, and usability of screen-based translation.
