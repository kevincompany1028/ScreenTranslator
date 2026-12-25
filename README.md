# ScreenTranslator

A system-wide screen translator for macOS powered by local AI models.

ScreenTranslator recognizes text displayed on your screen, translates it through a local Ollama model, and displays translated text directly over the desktop. It works at the screen-capture level rather than relying on browser extensions or application-specific integrations.

## Features

- **System-wide translation:** Translate visible text in websites, documents, and desktop applications.
- **Full-screen and region capture:** Capture the main display or select and resize a specific translation region.
- **On-device OCR:** Use Apple Vision to recognize text and its screen coordinates. On macOS 26 or later, document OCR also groups related text into paragraphs.
- **Local AI translation:** Use Ollama with `gemma4:latest` by default, without requiring a cloud translation API key.
- **Incremental updates:** Skip identical frames, track recognized text across frames, reuse cached translations, and prioritize newly changed text.
- **Language detection:** Skip text confidently identified as already being in the selected target language.
- **Translation overlays:** Display translations near the original text, automatically fit font sizes, and allow individual translations to be hidden, restored, or repositioned.
- **Localized interface:** Automatically select the menu bar and permission alert language based on macOS language preferences or the app-specific language setting.
- **Latency monitoring:** Inspect screen-change-to-OCR latency and individual translation durations from the menu bar.

## Supported interface languages

- English (`en`)
- Traditional Chinese (`zh-Hant`)
- Simplified Chinese (`zh-Hans`)
- Japanese (`ja`)
- Korean (`ko`)

The menu bar and screen recording permission alerts are localized using Apple’s String Catalog (`Localizable.xcstrings`). The interface follows macOS language preferences or the app-specific language setting, with English as the default fallback. Restart ScreenTranslator after changing the app language.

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
| Select Translation Region… | Select a screen region to translate |
| Use Full Screen | Use the full main display |
| Start Capture | Start screen capture and translation |
| Stop Capture | Stop capture |
| Target Language | Choose the target language |
| Toggle Translation Overlay | Toggle the translation overlay |
| Recheck Permissions | Check screen recording permission again |
| Open Screen Recording Settings | Open the relevant system settings |
| Quit ScreenTranslator | Quit the application |

A capture preview window opens when capture starts. Closing it stops capture. Hover over an individual translation's checkbox to toggle its visibility. Hover over its move handle to activate repositioning, then move the pointer; holding still ends the move.

## Architecture

```mermaid
flowchart TD
    A[ScreenCaptureService] --> B[ExactFrameGate]
    B --> C{OCR service}
    C -->|macOS 26+| D[DocumentOCRService]
    C -->|Earlier macOS| E[VisionOCRService]
    D --> F[NearestTextTracker]
    E --> F
    F --> G[TranslationCoordinator]
    G <--> H[TranslationCache]
    H <--> I[OllamaTranslationProvider]
    I <--> J[Local Ollama API]
    G --> K[TransparentOverlayRenderer]
    K --> L[OverlayCanvas]
```

| Source file | Responsibility |
| --- | --- |
| `AppDelegate.swift` | Menu bar, permissions, service protocols, and latency metrics |
| `ScreenCaptureService.swift` | ScreenCaptureKit integration, capture preview, region selection and resizing |
| `VisionOCRService.swift` | Vision OCR, frame comparison, text tracking, and interactive overlay rendering |
| `DocumentOCRService.swift` | Document recognition and paragraph continuation merging |
| `TranslationPipeline.swift` | Language detection, translation coordination, caching, and Ollama integration |
| `Localizable.xcstrings` | Localized menu labels and screen recording permission alerts |

## Model configuration

ScreenTranslator uses `gemma4:latest` as its default translation model. You can replace it with another Ollama-compatible model by following these steps.

### 1. Download your preferred model

For example:

```bash
ollama pull qwen3:8b
ollama list
```

### 2. Change the translation model

Open `ScreenTranslator/TranslationPipeline.swift` and locate the initializer of `OllamaTranslationProvider` (around line 176).

Change:

```swift
model: String = "gemma4:latest",
```

To:

```swift
model: String = "qwen3:8b",
```

Use the exact model name shown by `ollama list`. Alternatively, pass `model: "qwen3:8b"` explicitly to `OllamaTranslationProvider()` in `ScreenTranslator/ScreenCaptureService.swift` (around line 87), instead of changing the default initializer.

### 3. Update the translation cache version

In `ScreenTranslator/ScreenCaptureService.swift`, locate the initialization of `TranslationCoordinator` (around line 87) and change:

```swift
version: "ollama-gemma4-1"
```

To:

```swift
version: "ollama-qwen3-8b-1"
```

The version identifier is part of the translation cache key. The current cache is in memory; updating the identifier keeps the configuration consistent with the selected model.

### 4. Rebuild and run

Build and run ScreenTranslator again in Xcode. Ensure Ollama is running locally.

**Note:** Translation quality, inference speed, and memory consumption vary by model and hardware. The model must work with the Ollama `/api/chat` endpoint and the provider's request format. The example model has not been tested with this project. Model selection is currently configured in source code rather than through the application's user interface.

## Privacy

Screen capture and OCR are performed locally. The default provider sends recognized text (not screen images) to the local Ollama endpoint. The app excludes its own windows and the mouse cursor from capture. No cloud translation service is required by the default configuration. Privacy depends on keeping the inference service local and on its configuration; recognized text may also be retained in the in-memory translation cache.

## Tests

The project includes unit tests for document OCR, translation caching, text tracking, frame comparison, incremental translation, obsolete results, and overlay behavior, as well as a UI test target. Run tests using **Product → Test** (`⌘U`) in Xcode.

## Current limitations

- Translation latency and quality depend on model size, hardware, and the amount of recognized text. Translation requests are processed sequentially.
- Small or low-resolution text may not be recognized reliably.
- Translation boxes and their controls may overlap original content or neighboring boxes.
- Language detection may be unreliable for short or mixed-language text.
- Full-display capture currently defaults to the main display rather than translating all monitors simultaneously.
- Aggregate translation latency is not currently displayed because its measurement can reset as OCR results change.

## Project status

ScreenTranslator is a working prototype under development. Its focus is exploring system-wide, local-AI-powered translation and improving the latency, accuracy, and usability of screen-based translation.
