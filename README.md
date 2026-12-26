# ScreenTranslator

A system-wide screen translator for macOS powered by local AI models.

ScreenTranslator recognizes text displayed on your screen, translates it through a local Ollama model, and displays translated text directly over the desktop or in a dedicated, resizable subtitle window. It works at the screen-capture level rather than relying on browser extensions or application-specific integrations.

## Features

- **Quick-access toolbar:** Open the floating translation toolbar with Command + Shift + Y or the menu bar. Choose the capture region, mode, and target language, then Start or Stop.
- **System-wide translation:** Translate visible text in websites, documents, and desktop applications.
- **Full-screen and region capture:** Capture the main display or select and resize a specific translation region.
- **On-device OCR:** Use Apple Vision to recognize text and its screen coordinates. On macOS 26 or later, document OCR also groups related text into paragraphs.
- **Local AI translation:** Use Ollama with `gemma4:latest` by default, without requiring a cloud translation API key.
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

The menu bar, translation toolbar, screen recording permission alerts, subtitle window title, and subtitle font-control tooltips are localized using Apple’s String Catalog (`Localizable.xcstrings`). The interface follows macOS language preferences or the app-specific language setting, with English as the default fallback. Restart ScreenTranslator after changing the app language.

The interface language is independent of the translation target language.

## Supported target languages

Traditional Chinese (default), Simplified Chinese, English, Japanese, Korean, Spanish, French, German, Portuguese, and Italian.

Actual recognition and translation quality depend on Apple Vision and the selected AI model.

## Getting started

### Requirements

- A Mac running macOS 26 or later.
- A recent Xcode and Swift toolchain supporting the concurrency features used in the source code, including `@concurrent`.
- [Ollama](https://ollama.com/) installed locally.
- Sufficient memory and computing resources for the selected model.

**OCR compatibility:**

- **macOS 26+:** Automatically uses `DocumentOCRService` for document text recognition and paragraph grouping.
- **Earlier macOS versions:** The source automatically falls back to `VisionOCRService` for standard text recognition, provided the app can run on that OS version. Compatibility with earlier macOS versions has not been verified.

### 1. Set up Ollama

Install Ollama and download the default model:

```bash
ollama pull gemma4:latest
```

Make sure Ollama is running. If it is not already running, start it with:

```bash
ollama serve
```

Check the local service:

```bash
curl http://localhost:11434/api/tags
```

### 2. Build the application

Open `ScreenTranslator.xcodeproj` in Xcode, select the ScreenTranslator target, configure signing if necessary, and run the application.

### 3. Grant screen recording permission

Allow ScreenTranslator to capture the screen in **System Settings → Privacy & Security → Screen Recording** (the label may vary by macOS version). Restart the app if required.

### 4. Start translating

The app runs in the menu bar. Menu labels are localized automatically; the instructions below use English labels for consistency.

| Menu item | Action |
| --- | --- |
| Open Translation Toolbar… | Open or close the quick-access toolbar (Command + Shift + Y) |
| Select Translation Region… | Select a screen region to translate |
| Use Full Screen | Use the full main display in General Mode |
| Start Capture | Start screen capture and translation |
| Stop Capture | Stop capture |
| Target Language | Choose the target language |
| Translation Mode → General Mode / Subtitle Mode | Select the translation display mode |
| Toggle Translation Overlay | Show or hide general-mode overlays or the subtitle translation window |
| Recheck Permissions | Check screen recording permission again |
| Open Screen Recording Settings | Open the relevant system settings |
| Quit ScreenTranslator | Quit the application |

Starting from **Start Capture** in the menu opens the optional diagnostic capture preview; closing that preview stops capture. Starting from the toolbar runs the same translation session without creating a preview window.

### Quick-access toolbar

1. Press **Command + Shift + Y**, or select **Open Translation Toolbar…** in the menu.
2. Choose **Full Screen** or **Selected Region**. Clicking **Selected Region** immediately opens the region selector. Drag a rectangle, or press Esc to cancel. The toolbar reappears; choosing a region does not start translation.
3. Choose **General Mode** or **Subtitle Mode**. Subtitle Mode requires a selected region. If you select it in the toolbar without an existing region, the selector opens immediately.
4. Choose the **Target Language**, then press **Start**. The toolbar hides and capture starts after authorization. If a required region is missing, select one first and press Start again.
5. Reopen the toolbar to change the target language while translating, or press **Stop**. Changing the target language does not restart screen capture.

Scope, mode, and target language are shared with the menu and remembered between launches. The region rectangle itself is not persisted. A saved region scope therefore requires a new rectangle after relaunch. On first launch, the default scope is Selected Region, as in the previous toolbar. Choosing Full Screen switches a region-only mode back to General Mode. Selecting a different mode or capture region from the menu while capture is active stops the existing session; the toolbar disables those options while capture is active. Closing the blue region border hides its handles but does not clear the selected capture region.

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
3. Choose the desired **Target Language**.
4. Select **Use Full Screen**, or choose **Select Translation Region…** and draw the region you want to translate.
5. Select **Start Capture**.
6. Hover over an individual translation's checkbox to toggle its visibility. Hover over its move handle to activate repositioning, then move the pointer; holding still ends the move.
7. Select **Stop Capture** when finished.

### Subtitle Mode

Subtitle Mode separates the input region (the original subtitles on the screen) from the output window (the translated subtitles). This avoids changing the window's position or font size whenever subtitle length changes.

1. Open a video that displays visible source-language subtitles.
2. In the ScreenTranslator menu, choose **Translation Mode → Subtitle Mode**.
3. Choose the desired **Target Language**.
4. Select **Select Translation Region…** and draw a tight region around the original subtitle area, leaving enough space for multiple lines. Avoid unrelated on-screen text.
5. Select **Start Capture**. If no region has been selected, the app opens the region selector first; finish selecting the region, then select **Start Capture** again.
6. A separate **Subtitle Translation** window opens. Move it wherever you prefer, for example beneath or beside the video, and resize it to fit your viewing setup.
7. Use **A−** or **A+** in the subtitle window to decrease or increase the font size in 2 pt steps. The font size stays fixed between subtitle updates. Long translations wrap automatically; if they do not fit vertically, scroll within the window or resize it.
8. Select **Toggle Translation Overlay** to hide or restore the subtitle window without stopping capture. Closing the subtitle translation window also hides it without stopping capture.
9. Select **Stop Capture** to stop translation and close the output window.

The subtitle window is a floating panel, configured to remain visible when switching apps and to work across desktop Spaces, including full-screen auxiliary window behavior. Its last position, size, and selected font size are saved for future sessions. Full-screen and multi-display window behavior may vary by macOS setup.

Switching between General Mode and Subtitle Mode stops the current capture. Select **Start Capture** again to begin translating in the new mode.

**Tip:** Subtitle Mode uses OCR on subtitles already rendered on screen. It does not transcribe video audio or download subtitle tracks. Keep the selected capture region aligned with the source subtitles, and use a sufficiently fast local model to keep up with changing text.

## Architecture

ScreenTranslator uses a protocol-oriented, dependency-injected architecture. The menu, toolbar, global shortcut, and optional preview are presentation adapters. The application layer controls the capture lifecycle, manages shared state, and routes OCR results without referencing those concrete UI classes.

```mermaid
flowchart TD
    R[AppComposition] -. injects .-> M[MenuBarController]
    R -. injects .-> T[TranslationToolbarController]
    R -. registers .-> H[GlobalShortcutManager]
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
    F --> P[TranslationOutputPipeline]
    F -. preview snapshots .-> W[CapturePreviewController]
    P --> G[TranslationCoordinator]
    G <--> A[TranslationCache]
    A <--> L[TranslationProvider]
    L --> API[Local Ollama API]
    P --> X[Registered mode handlers]
    X --> E[General overlay]
    X --> B[Subtitle window]
```

| Directory / component | Responsibility |
| --- | --- |
| `AppDelegate.swift` and `Composition/AppComposition.swift` | App lifecycle and dependency composition; choose the OCR, provider, input strategies, renderers, and UI adapters |
| `Domain/` | Shared state, capture models, service contracts, translation configuration and session interface |
| `Application/TranslationSessionController.swift` | Single source of session state; permission coordination, region selection, mode/language changes, serialized start/stop/restart, and error publication |
| `Application/OCRFrameProcessor.swift` | Duplicate-frame detection, OCR scheduling, tracking, obsolete result rejection and optional preview snapshots |
| `Application/TranslationOutputPipeline.swift` | Registered input/output mode strategies, translation cache/coordinator and visibility control |
| `Application/SubtitleInputAssembler.swift` | Combine subtitle OCR blocks, normalize whitespace and maintain subtitle identity |
| `Application/LatencyMetrics.swift` | Observable latency measurements |
| `Services/Capture/` | ScreenCaptureKit adapter and display geometry |
| `Services/OCR/` | Automatic OCR selection, Vision/Document OCR, frame gates and text tracking |
| `Services/Translation/` | Source-language matching and the Ollama provider (translation cache and scheduling are in `Application/TranslationPipeline.swift`) |
| `Services/Preferences/` | UserDefaults persistence using the existing preference keys |
| `Presentation/` | Menu, toolbar, global hotkey, optional preview, region selection/border, permission alerts, general overlay and subtitle window |
| `Localizable.xcstrings` | The original localized interface strings |

A session has an explicit phase (idle, selecting region, starting, running, reconfiguring or stopping). Capture operations wait for earlier operations to finish; generation tokens prevent callbacks from obsolete capture streams from reaching the new session. OCR runs independently of the preview window. A canceled OCR request may still finish, but its result is rejected before updating text tracking or translation.

In Subtitle Mode, a new subtitle ID is assigned when the normalized source text changes. Repeated OCR results with the same text retain their identity, while empty OCR results clear the current subtitle. The shared translation coordinator checks whether the translated input is still current before rendering its result. The subtitle renderer updates only the content of the existing output window; it does not recompute the window frame or font size.

See [ARCHITECTURE.md](ARCHITECTURE.md) for dependency rules, extension examples and the migration verification checklist.

## Model configuration

ScreenTranslator uses `gemma4:latest` as its default translation model. You can replace it with another Ollama-compatible model by following these steps.

### 1. Download your preferred model

For example:

```bash
ollama pull qwen3:8b
ollama list
```

### 2. Change the translation model

Open `ScreenTranslator/Composition/AppComposition.swift`. In the `TranslationOutputPipeline` initialization, change:

```swift
provider: OllamaTranslationProvider(model: "gemma4:latest"),
cacheVersion: "ollama-gemma4-1",
```

For example:

```swift
provider: OllamaTranslationProvider(model: "qwen3:8b"),
cacheVersion: "ollama-qwen3-8b-1",
```

Use the exact model name shown by `ollama list`. Both translation modes share this provider. The provider implementation is in `ScreenTranslator/Services/Translation/OllamaTranslationProvider.swift`. The endpoint defaults to `http://localhost:11434/api/chat`.

### 3. Keep the translation cache version aligned with your model

The cache version in the composition root is part of the translation cache key. Change it when changing the model or prompt behavior. A new provider can implement the existing `TranslationProvider` protocol and be injected here without changing the toolbar, menu, OCR, or session controller.

### 4. Rebuild and run

Build and run ScreenTranslator again in Xcode. Ensure Ollama is running locally.

**Note:** Translation quality, inference speed, and memory consumption vary by model and hardware. The model must work with the Ollama `/api/chat` endpoint and the provider's request format. The example model has not been tested with this project. Model selection is currently configured in source code rather than through the application's user interface.

## Privacy

Screen capture and OCR are performed locally. The default provider sends recognized text (not screen images) to the local Ollama endpoint. The app excludes its own windows and the mouse cursor from capture. No cloud translation service is required by the default configuration. Privacy depends on keeping the inference service local and on its configuration; recognized text may also be retained in the in-memory translation cache.

## Tests

The project includes unit tests for document OCR, translation caching, text tracking, frame comparison, incremental translation, obsolete results, and overlay behavior, as well as a UI test target. `SubtitleInputAssemblerTests.swift` adds tests for stable subtitle identity, changed subtitle identity, reading order, and clearing/resetting subtitle input. The overlay regression assertions were updated to reflect the uploaded project’s existing top-left layout rather than the older right-side layout. The refactor also includes dependency-injected unit tests for shared state, live language changes, region selection/cancellation, permission denial, capture failure, canceled startup, resizing, obsolete callbacks, OCR independence, mode routing, and existing preference keys. Run tests using **Product → Test** (`⌘U`) in Xcode. The original project and test deployment settings are retained. The exported refactor was statically checked, but macOS/Xcode compilation and runtime tests were not available in the preparation environment. See ARCHITECTURE.md for manual regression checks.

## Current limitations

- Translation latency and quality depend on model size, hardware, and the amount of recognized text. Translation requests are processed sequentially.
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
