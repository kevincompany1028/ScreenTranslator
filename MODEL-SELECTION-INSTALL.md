# ScreenTranslator — Ollama model selection patch

Apply on top of the extensible-architecture project with the live mode switch,
movable region, and persistent toolbar patches applied. This is a source patch,
not a complete Xcode project.

1. Copy the contents of `ScreenTranslator/` into the matching app source folder,
   adding the new files and replacing the existing ones. Do the same for
   `ScreenTranslatorTests/`. Preserve the directory structure.
2. Use the included `Localizable.xcstrings` to replace the existing catalog if
   it has no other custom edits. Otherwise merge its 15 new keys into your
   modified catalog. The original 44 keys are unchanged.
3. Confirm the new Swift files belong to the appropriate app or unit-test
   target. The supplied project uses synchronized source folders.
4. Build and run on macOS, with Ollama running on 127.0.0.1:11434.

## Usage

- Open the status-bar menu and select **Translation Model**.
- Only installed models advertising the `completion` capability are listed.
  Recognizable cloud/remote models are excluded based on metadata and model
  names. The list is a candidate list, not a certification of translation
  quality or language coverage.
- The app remembers the selected model name. On first launch it prefers
  `gemma4:latest` only if verified, or the sole verified candidate if there is
  only one. Otherwise the user must choose a model.
- Select a model while capture is running to clear the old translation and
  retranslate the current OCR results, without restarting capture/OCR or the
  subtitle window. Model loading may take time, especially for large models.
- After installing/removing/updating a model, click **Refresh Models**. This
  also retries the currently selected model on the latest OCR text. If the
  saved model disappears or the server cannot be queried, translation is
  suspended; the previous preference is retained. Refresh/select again to
  resume without stopping an active capture.
- For a strict offline setup, disable cloud features in Ollama itself. The app
  does not change Ollama's configuration, download models, or pre-load them.

## Manual checks

- Ollama unavailable: a status row is shown and Start reports an error.
- List includes a local chat model but excludes a known embedding-only and
  remote model. Install a new model in Ollama and refresh: it appears.
- Choose another model, restart ScreenTranslator: the chosen model is restored.
- Start capture on a static region and switch models several times. New
  translations appear without a new OCR frame. A delayed old result must
  never overwrite a new result. Stop and restart, and test Subtitle Mode too.
- Delete the selected model and refresh. Select a new model to resume.
- Confirm General/Subtitle mode and target-language switching still work,
  region movement still works, and Start/Stop still keep the toolbar visible.
- Run the unit tests using Product > Test (Command-U).

Static structural, localization, and archive checks were completed. Xcode
compilation, the XCTest suite, and a live Ollama instance were not available
in the preparation environment.
