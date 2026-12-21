# Unified Local Studio Apple App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship one native macOS/iOS app that builds cleanly, browses ~10k offline prompts, imports the local Core ML models, and is fully English + Arabic (RTL).

**Architecture:** Extend the existing SwiftUI app in `apple/` (Shared/, macOS/, iOS/). Prompt data is a bundled compact JSONL resource parsed lazily by a new `PromptCatalog` (pure, unit-tested), shown in a new `PromptBrowserView` sheet opened from the Prompt card and feeding `CreateSession.prompt`. Model import reuses `ModelLibrary.importModel`. `project.yml` stays the source of truth; regenerate with `apple/scripts/generate-project.sh`.

**Tech Stack:** Swift 5 / SwiftUI / Observation, XcodeGen, Xcode 27.3, XCTest, Core ML Stable Diffusion (SPM), String Catalogs (`Localizable.xcstrings`).

**Spec:** `docs/superpowers/specs/2026-12-22-unified-apple-app-design.md`

All paths are relative to `Portable-Local-Studio/apple/` unless stated.

## Global Constraints

- Edit `project.yml`, then run `scripts/generate-project.sh`; never hand-edit `LocalStudio.xcodeproj/project.pbxproj`.
- Deployment targets: iOS 17.0, macOS 14.0. Swift 5 language mode.
- Do not discard the existing uncommitted changes in `Portable-Local-Studio` (15 modified files). Commit them as their own commit first (Task 1) once they build.
- Do not touch `../../skills`, `../../Portable-Local-Studio (root copy)`, or `app/`.
- Models are never copied into the app bundle (`BundledModels/` stays git-ignored and optional).
- The prompt library works fully offline; no network calls.
- Every user-visible string goes in `Shared/Localizable.xcstrings` with `en` and `ar` values.
- Commit messages end with the line `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`.

## Review Focus

- Explicit content: ~39% (4,079 of 10,386) of the Civitai prompts contain explicit terms. The browser must hide them by default and show them only after the user turns on an "Include mature prompts" toggle. Search and Random must respect the toggle.
- Malformed or blank lines in `prompts.jsonl` must be skipped, not crash the loader or shift IDs.
- Prompts use SDXL/Pony syntax (`score_9`, `BREAK`, `((x:1.5))`). The app's default model is SD 1.5 with a token limit. Using a prompt must not crash; show the existing token counter result as-is.
- Empty search results and an empty catalog show an empty state, and Random never traps on an empty list.
- Importing a model whose name already exists must report `alreadyExists` and not overwrite it.
- Arabic strings with format specifiers (`%@`, `%lld`) must keep the same specifiers and count as English.
- RTL: chevrons, sheets, and the prompt browser must mirror under the Arabic locale.

---

### Task 1: Build baseline and test target

**Files:**
- Modify: `project.yml` (add `LocalStudioMacTests` unit-test target depending on `LocalStudioMac`)
- Create: `Tests/SmokeTests.swift`

**Interfaces:**
- Produces: a runnable `LocalStudioMacTests` target (`@testable import Underss`; use the module name the Mac target produces, check `PRODUCT_MODULE_NAME` in the generated project), used by Tasks 2 to 4.

- [ ] **Step 1:** Run `scripts/generate-project.sh`, then `xcodebuild -project LocalStudio.xcodeproj -scheme LocalStudioMac -destination 'platform=macOS' build`. Expected: record the result. Fix compile errors in the 15 modified files only (no refactors) until `BUILD SUCCEEDED`.
- [ ] **Step 2:** Do the same for `-scheme LocalStudioiOS -destination 'generic/platform=iOS Simulator'`. Fix errors until it succeeds. If it needs signing, pass `CODE_SIGNING_ALLOWED=NO`.
- [ ] **Step 3:** Add the test target in `project.yml` (`type: bundle.unit-test`, `platform: macOS`, `sources: [Tests]`, dependency on `LocalStudioMac`, `GENERATE_INFOPLIST_FILE: YES`) and a scheme test action. Add `SmokeTests.testStyleNoneLeavesPromptUntouched` asserting `PromptStyle.none.apply(to: "a cat") == "a cat"`.
- [ ] **Step 4:** Regenerate, then run `xcodebuild ... -scheme LocalStudioMac -destination 'platform=macOS' test`. Expected: 1 test passes.
- [ ] **Step 5:** Commit the pre-existing work and the build fixes separately: `git add -A apple && git commit -m "Fix build; add unit-test target"`.

---

### Task 2: PromptCatalog (data layer)

**Files:**
- Create: `scripts/prepare-prompts.py` (one-off converter), `Shared/Resources/prompts.jsonl` (generated), `Shared/Core/PromptCatalog.swift`
- Modify: `project.yml` (add `Shared/Resources/prompts.jsonl` as a resource of both app targets)
- Test: `Tests/PromptCatalogTests.swift`

**Interfaces:**
- Produces:
  - `struct CatalogPrompt: Identifiable, Hashable { let id: Int; let text: String; let isMature: Bool }`
  - `struct PromptCatalog { init(entries: [CatalogPrompt]); static func parse(jsonl: String) -> [CatalogPrompt]; static func bundled() -> PromptCatalog; func search(_ query: String, includeMature: Bool, limit: Int) -> [CatalogPrompt]; func random(includeMature: Bool) -> CatalogPrompt? }`
  - `static func isMature(_ text: String) -> Bool` (case-insensitive match on a fixed term list, including `rating_explicit`, `nsfw`, `nipples`, `pussy`, `topless`, `nude`, `naked`, `cum`, `penis`, `sex`).

- [ ] **Step 1: Write failing tests** in `PromptCatalogTests`:
  - `testParseSkipsBlankAndMalformedLines`: input `"{\"id\":1,\"prompt\":\"a cat\"}\n\nnot json\n{\"id\":2,\"prompt\":\"a dog\"}"` gives ids `[1, 2]`.
  - `testMatureFlagging`: `isMature("score_9, rating_explicit, 1girl") == true`, `isMature("a cat on a sofa") == false`.
  - `testSearchHidesMatureByDefault`: with entries "sunset beach" and "nude beach", `search("beach", includeMature: false, limit: 10)` has one result; with `true` it has two.
  - `testSearchIsCaseInsensitiveAndLimited`.
  - `testRandomOnEmptyReturnsNil`.
  - `testBundledCatalogHasThousandsOfPrompts`: `PromptCatalog.bundled().count > 10_000`.
- [ ] **Step 2:** Run the tests. Expected: FAIL (types undefined).
- [ ] **Step 3:** `scripts/prepare-prompts.py` reads `../../civitai-prompts/data/prompts.jsonl`, drops entries with blank prompts, collapses runs of whitespace, trims, and writes `Shared/Resources/prompts.jsonl` as lines of `{"id":N,"prompt":"..."}`. Run it. Implement `PromptCatalog` in `Shared/Core/PromptCatalog.swift`; `bundled()` loads `Bundle.main` / `Bundle(for:)` resource `prompts`; the mature flag is computed once at parse time.
- [ ] **Step 4:** Run the tests. Expected: all PASS.
- [ ] **Step 5:** Commit: `git add -A apple && git commit -m "Add offline prompt catalog"`.

---

### Task 3: Prompt browser UI

**Files:**
- Create: `Shared/Create/PromptBrowserView.swift`
- Modify: `Shared/Create/PromptCard.swift` (add a "Browse prompts" button next to Surprise me, near line 167), `Shared/Core/AppSettings.swift` (add `SettingsKey.showMaturePrompts`), `Shared/Localizable.xcstrings`
- Test: `Tests/PromptBrowserModelTests.swift`

**Interfaces:**
- Consumes: `PromptCatalog` (Task 2), `CreateSession.prompt: String`.
- Produces: `@Observable @MainActor final class PromptBrowserModel { init(catalog: PromptCatalog, defaults: UserDefaults); var query: String; var includeMature: Bool; private(set) var results: [CatalogPrompt]; func shuffle() }` and `struct PromptBrowserView: View { init(onUse: @escaping (String) -> Void) }`.

- [ ] **Step 1: Write failing tests:** `testIncludeMatureDefaultsToFalseAndPersists` (a new model with a fresh `UserDefaults(suiteName:)` has `includeMature == false`; set it to true, and a second model on the same suite reads true), `testResultsUpdateWhenQueryChanges`, `testShufflePicksOneResultAndRespectsMatureFlag`.
- [ ] **Step 2:** Run the tests. Expected: FAIL.
- [ ] **Step 3:** Implement the model and a sheet view: search field, "Include mature prompts" toggle, list of prompt rows (3-line truncation), a "Random" toolbar button, and "Use" on each row, which calls `onUse`, sets `session.prompt` and dismisses. Show `ContentUnavailableView` for empty results. Use leading/trailing, not left/right, so RTL mirrors. Add the new strings with `en` and `ar` values.
- [ ] **Step 4:** Run the tests, build both schemes, then launch the Mac app (`xcodebuild ... build`, then open the built `.app`) and check: sheet opens, search filters, mature toggle changes results, Use fills the prompt.
- [ ] **Step 5:** Commit: `git commit -am "Add prompt browser sheet"` (use `git add -A apple`).

---

### Task 4: Import models from a folder (macOS)

**Files:**
- Modify: `Shared/Core/ModelLibrary.swift` (add `importableItems(in:)`), `Shared/Core/ModelCatalog.swift` (add `importAll(from:)`), `Shared/Models/ModelsView.swift` (macOS "Import from folder…" button), `Shared/Localizable.xcstrings`
- Test: `Tests/ModelImportTests.swift`

**Interfaces:**
- Produces: `ModelLibrary.importableItems(in directory: URL) -> [URL]` (the `.zip` files and Core ML model folders directly inside `directory`; ignores `.safetensors` and others) and `ModelCatalog.importAll(from directory: URL) async` (imports each item, skips ones that already exist, and collects errors in `errorMessage`).

- [ ] **Step 1: Write failing tests** using a temp directory: `testImportableItemsFindsZipsAndSkipsSafetensors` (creates `a.zip`, `b.safetensors`, a folder that is not a model; expects `[a.zip]`), `testImportableItemsFindsCoreMLFolder` (a folder holding `TextEncoder.mlmodelc/`, `VAEDecoder.mlmodelc/`, `Unet.mlmodelc/`, `vocab.json`, `merges.txt`).
- [ ] **Step 2:** Run the tests. Expected: FAIL.
- [ ] **Step 3:** Implement. `importAll` reuses `ModelLibrary.importModel(from:)`, treats `ModelLibraryError.alreadyExists` as a skip, and refreshes once at the end.
- [ ] **Step 4:** Run the tests. Expected: PASS. Then run the Mac app and use "Import from folder…" on `/Volumes/ad/02 - AI & Local Studio/Models`. Confirm `cyberrealistic`, `cyberrealistic-6bit` and the SD 1.5 model appear in the model menu and one loads. The `.safetensors` LoRA is skipped; Core ML Stable Diffusion cannot load LoRA files without conversion (a non-goal, noted in the Models screen help text).
- [ ] **Step 5:** Commit: `git add -A apple && git commit -m "Import models from a folder"`.

---

### Task 5: Complete Arabic localization and RTL

**Files:**
- Modify: `Shared/Localizable.xcstrings`, `Shared/AppShortcuts.xcstrings` if it has gaps
- Create: `Tests/LocalizationTests.swift`
- Reference: `../../LocalStudio Localizations/ar.xcloc/Localized Contents/ar.xliff` (417 of 543 targets filled)

**Interfaces:**
- Produces: `Localizable.xcstrings` where every key that is translatable has an `ar` entry with state `translated`.

- [ ] **Step 1: Write failing test** `testEveryStringHasArabic`, which loads `Shared/Localizable.xcstrings` (via `#filePath` relative path), and for every key without `"shouldTranslate": false` asserts an `ar` stringUnit exists, and `testFormatSpecifiersMatch`, which asserts the same multiset of `%@`, `%lld`, `%d`, `%f` specifiers in `en` (or the key) and `ar`.
- [ ] **Step 2:** Run the tests. Expected: FAIL listing the ~121 missing keys. (Skip keys that are pure format strings such as `%lld` by marking them `shouldTranslate: false`.)
- [ ] **Step 3:** Fill the missing `ar` values, first from the existing `ar.xliff` where present, then by translating the rest to Modern Standard Arabic in the same register as existing strings. Keep brand name and model names untranslated.
- [ ] **Step 4:** Run the tests. Expected: PASS. Run the Mac app with `-AppleLanguages "(ar)" -AppleTextDirection YES`; visit Create, Gallery, Models, Video, Settings and the prompt browser. Fix any clipped, unmirrored or untranslated text.
- [ ] **Step 5:** Commit: `git add -A apple && git commit -m "Complete Arabic localization"`.

---

### Task 6: Polish and final verification

**Files:**
- Modify: files found by the walkthrough (none predetermined)

- [ ] **Step 1:** Run the full test suite (`xcodebuild ... test`). Expected: all pass.
- [ ] **Step 2:** Build both schemes from clean (`xcodebuild clean build`). Expected: `BUILD SUCCEEDED` with no new warnings in the files this plan touched.
- [ ] **Step 3:** Launch the Mac app in English and Arabic and walk each screen: generate one image with an imported model using a prompt from the browser; confirm the image saves to the Gallery.
- [ ] **Step 4:** Fix the issues found, one commit each.
- [ ] **Step 5:** Write `apple/README` notes (short) on building, importing models and the prompt library, and commit.
