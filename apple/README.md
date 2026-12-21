# Underss — Apple app (macOS + iOS)

One SwiftUI codebase (`Shared/`, `macOS/`, `iOS/`) for local Stable Diffusion image generation with Core ML. English and Arabic (RTL).

## Build

`project.yml` is the source of truth; never edit `LocalStudio.xcodeproj/project.pbxproj` by hand.

```sh
brew install xcodegen          # once
scripts/generate-project.sh    # regenerate LocalStudio.xcodeproj
open LocalStudio.xcodeproj     # run scheme LocalStudioMac or LocalStudioiOS
```

Targets: macOS 14.0+, iOS 17.0+. Swift packages (ml-stable-diffusion, ZIPFoundation) resolve automatically.

## Tests

```sh
xcodebuild -scheme LocalStudioMac -destination 'platform=macOS' test
```

Covers the prompt catalog, prompt browser logic, model import and localization (22 tests).

## Importing models

Models are never bundled in the app (`BundledModels/` is git-ignored and optional). In the **Models** screen:

- **Import from folder…** picks a folder and imports every Core ML model folder and `.zip` in it.
- A model whose name already exists is reported as "already exists" and is not overwritten.
- `.safetensors` files (e.g. LoRAs) are skipped: Core ML Stable Diffusion cannot load them without conversion.

## Prompt library

About 10,000 prompts ship as `Shared/Resources/prompts.jsonl` and work fully offline. Open the browser from the Prompt card on the Create screen; pick one to fill the prompt field. Search and Random respect the filter.

- Prompts flagged as mature are hidden by default. Turn on **Include mature prompts** in the browser to show them.
- Many prompts use SDXL/Pony syntax (`score_9`, `BREAK`, `((x:1.5))`). The default model is SD 1.5, so the token counter may show them as over the limit; they are used as-is.
- `scripts/prepare-prompts.py` regenerates the JSONL from a source dataset.

## Localization

All user-visible strings live in `Shared/Localizable.xcstrings` with `en` and `ar` values (plus `ar.lproj/InfoPlist.strings`). To check RTL, run the app with `-AppleLanguages "(ar)" -AppleTextDirection YES`.
