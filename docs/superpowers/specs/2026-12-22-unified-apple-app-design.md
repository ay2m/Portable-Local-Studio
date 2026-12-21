# Unified Local Studio Apple App: Design

Status: approved by the user (option 2, in stages, with the assistant's calls).

## Intent
Turn the loose folder into one polished, runnable native Apple app (macOS + iOS) based on `Portable-Local-Studio/apple`. It ships with an offline prompt library, a path for the Core ML models, and English + Arabic localization.

## Goals
- `apple/LocalStudio.xcodeproj` builds cleanly for macOS (and iOS where feasible), including the current uncommitted edits.
- Built-in offline prompt browser from `civitai-prompts/data/prompts.jsonl` (~10,400 SDXL prompts): search, random, and "use in generator".
- Core ML models from `Models/` registered with the Model Store and imported or downloaded on demand.
- Complete English and Arabic localization with right-to-left layout, from `LocalStudio Localizations`.
- Final polish and test pass.

## Non-goals
- No changes to `skills/` (ElevenLabs skills, not part of the app).
- No changes to `Portable-Local-Studio (root copy)` (older upstream checkout).
- No rewrite of the cross-platform `app/` (web/Python) side.
- No bundling of multi-GB models inside the app binary.

## Anti-goals
- Breaking the existing Model Store, Video Studio, or image tools.
- Discarding the user's uncommitted work in `Portable-Local-Studio`.
- A prompt library that needs network access.

## Constraints
- Needs Xcode and the Apple SDKs locally. Verify this first.
- `project.yml` is the source of truth for the project (per the latest commit), so edit it and regenerate rather than hand-editing `project.pbxproj`.
- Models are large. They are imported or downloaded on demand, never copied into the bundle.
- Prompt data is bundled as a compact resource and parsed lazily.

## Approaches considered
1. Build and fix only. Lowest risk, but not "one product".
2. **Chosen:** staged merge into the Apple app. Each stage builds and is verified before the next.
3. A single web app. This discards the native work already done.

## Stages (the assistant's calls, approved)
1. Build check: build macOS and fix errors, and confirm the uncommitted edits compile.
2. Prompt library: bundle the JSONL, add a prompt picker view with search and random, and wire it into the generator.
3. Models: register the Core ML models with the Model Store as import-on-demand entries.
4. Localization: complete Arabic strings and verify RTL layout on the main screens.
5. Polish and test: run the app, check each screen, and fix issues.

## Left to the builder
Exact UI placement of the prompt picker, the prompt data format on disk, and the test approach for each stage.
