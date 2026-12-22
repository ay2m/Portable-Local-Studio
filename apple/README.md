# Underss — Apple app (macOS + iOS)

One SwiftUI codebase (`Shared/`, `macOS/`, `iOS/`) for local Stable Diffusion image generation with Core ML. English and Arabic (RTL).

## Build

`project.yml` is the source of truth; never edit `Underss.xcodeproj/project.pbxproj` by hand.

```sh
brew install xcodegen          # once
scripts/generate-project.sh    # regenerate Underss.xcodeproj
open Underss.xcodeproj     # run scheme UnderssMac or UnderssiOS
```

Targets: macOS 14.0+, iOS 17.0+. Swift packages (ml-stable-diffusion, ZIPFoundation) resolve automatically.

## Tests

```sh
xcodebuild -scheme UnderssMac -destination 'platform=macOS' test
```

Covers the prompt catalog and adapter, prompt browser logic, model import, localization and view snapshots (83 tests, 1 skipped because it needs a live `StudioServer`). Snapshot tests write PNGs to the temporary directory.

CI (`.github/workflows/ci.yml`) runs on every push and pull request on `macos-latest`: it regenerates the project with XcodeGen, runs the macOS tests and builds the iOS app for the simulator, unsigned.

## Importing models

Models are never bundled in the app (`BundledModels/` is git-ignored and optional). In the **Models** screen:

- **Import from folder…** picks a folder and imports every Core ML model folder and `.zip` in it.
- A model whose name already exists is reported as "already exists" and is not overwritten.
- `.safetensors` files (e.g. LoRAs) are skipped: Core ML Stable Diffusion cannot load them without conversion.

## Prompt library

About 10,000 prompts ship as `Shared/Resources/prompts.jsonl` and work fully offline. Open the browser from the Prompt card on the Create screen; pick one to fill the prompt field. Search and Random respect the filter.

- Prompts flagged as mature are hidden by default. Turn on **Include mature prompts** in the browser to show them.
- Many prompts use SDXL/Pony syntax (`score_9`, `BREAK`, `((x:1.5))`). With **Adapt for SD 1.5** on (the default), the browser removes those tags and weights and shortens the prompt to the 75-token limit at tag boundaries. The detail view shows what was removed and keeps the original under **Original**. If nothing is left after adapting, the original prompt is used instead. Turn the switch off to use prompts as-is.
- Category chips (Portrait, Landscape, Anime, Fantasy, Sci-fi, Architecture, Animals, Food) narrow search, Random, Favorites and Recent. They never show mature prompts while that toggle is off.
- **Use** fills the prompt field; **Use & generate** fills it and starts generation when the app is ready. With no model loaded or generation busy, only the prompt is set and the Create screen shows its usual not-ready message.
- `scripts/prepare-prompts.py` regenerates the JSONL from a source dataset.

## Localization

All user-visible strings live in `Shared/Localizable.xcstrings` with `en` and `ar` values (plus `ar.lproj/InfoPlist.strings`). To check RTL, run the app with `-AppleLanguages "(ar)" -AppleTextDirection YES`.
