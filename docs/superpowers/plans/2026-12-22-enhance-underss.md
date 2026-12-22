# Enhance Underss Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Adapt library prompts for SD 1.5, add category filters and use-and-generate, verify EN/AR rendering, add CI.

**Architecture:** Pure `PromptAdapter` and `PromptCategory` in `Shared/Core`; `PromptBrowserModel` and `PromptBrowserView` consume them; snapshot tests render views with `ImageRenderer`; one workflow file for CI.

**Tech Stack:** Swift 5 / SwiftUI / Observation, XCTest, XcodeGen, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-22-enhance-underss-design.md`

## Global Constraints

- Paths are relative to `apple/` unless stated. Module name for tests: `@testable import Underss`; scheme `UnderssMac`; project `Underss.xcodeproj`.
- Edit `project.yml` then run `scripts/generate-project.sh`; never hand-edit `project.pbxproj` (revert Xcode's incidental rewrites with `git checkout -- Underss.xcodeproj/project.pbxproj` before committing unless `project.yml` changed).
- Every new user-visible string goes in `Shared/Localizable.xcstrings` with `en` and `ar` (Modern Standard Arabic, plain register); `LocalizationTests` must stay green.
- Use leading/trailing, not left/right. iOS 17.0 / macOS 14.0. No network calls in the library.
- Do not touch `app/`, `Models/`, `Data/`. Commit messages end with the line `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`.
- Test command: `cd apple && xcodebuild -project Underss.xcodeproj -scheme UnderssMac -destination 'platform=macOS' -derivedDataPath <scratch> test`. iOS check: `-scheme UnderssiOS -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build`.

## Review Focus

- A prompt that is entirely Pony tags adapts to an empty string; "Use" must not set an empty prompt (fall back to the original and show a notice).
- Weights with nesting, decimals and unbalanced brackets (`((a:1.5)`, `(a:.8)`, `[a]`) must not crash and must not leave stray brackets or colons-with-numbers.
- Trimming must cut at tag boundaries, never mid-word, and never return more than the token limit when a counter is available.
- Category chips combined with the mature toggle and search: chips never reveal mature prompts with the toggle off.
- "Use and generate" when no model is loaded or generation is busy: no crash, no silent no-op (show the existing not-ready behavior).
- Arabic/RTL: chips scroll and mirror; adapted-prompt text stays LTR like the prompt field.

---

### Task 1: PromptAdapter

**Files:**
- Create: `Shared/Core/PromptAdapter.swift`, `Tests/PromptAdapterTests.swift`

**Interfaces:**
- Produces: `struct AdaptedPrompt: Equatable { let text: String; let removed: [String]; let wasTrimmed: Bool }` and `enum PromptAdapter { static func adapt(_ text: String, tokenLimit: Int = 75, tokenCount: ((String) -> Int?)? = nil) -> AdaptedPrompt }`.

- [ ] **Step 1: Write failing tests** (`PromptAdapterTests`), exact assertions:
  - `testStripsPonyTags`: `adapt("score_9, score_8_up, rating_explicit, source_anime, a cat on a sofa").text == "a cat on a sofa"` and `removed` contains `"score_9"`, `"rating_explicit"`.
  - `testRemovesBreakKeyword`: `adapt("a, BREAK, b").text == "a, b"`; also handles `"a BREAK b"` giving `"a, b"`.
  - `testUnwrapsWeights`: `adapt("((indoors:1.5)), (barn:.8), (hay:1.2)").text == "indoors, barn, hay"`.
  - `testUnbalancedBracketsDoNotCrashOrLeakSyntax`: `adapt("((a:1.5), b)").text` has no `(`, `)`, or `:1.5`.
  - `testDropsLoraTags`: `adapt("<lora:foo:0.8>, a dog").text == "a dog"`.
  - `testDedupesCaseInsensitively`: `adapt("Red, red, RED, blue").text == "Red, blue"`.
  - `testCollapsesWhitespaceAndNewlines`.
  - `testAllPonyBecomesEmpty`: `adapt("score_9, score_8_up").text == ""`.
  - `testTrimsToTokenLimitAtTagBoundary`: with `tokenCount: { $0.split(separator: " ").count }` (count words) and `tokenLimit: 5`, input `"a b, c d, e f, g h"` gives `"a b, c d"` and `wasTrimmed == true`.
  - `testWithoutCounterUsesCharacterHeuristic`: input of 600 characters of comma-separated tags with `tokenCount: nil` returns at most 300 characters (limit × 4), cut at a comma.
  - `testShortPromptUntouchedAndNotTrimmed`.
- [ ] **Step 2:** Run tests; expected FAIL (types undefined).
- [ ] **Step 3: Implement** in `PromptAdapter.swift`: split on commas (and standalone `BREAK`/newlines), strip weights with a regex that handles `(`…`:n)` and nested parens by iterative unwrapping, drop tokens matching `^(score_\d+(_up|_down)?|source_\w+|rating_\w+|BREAK)$` case-insensitively and `<lora:…>` / `<lyco:…>`, dedupe, rejoin with `", "`, then trim whole tags from the end while `tokenCount(text) > tokenLimit` (or `text.count > tokenLimit * 4` without a counter). Record every removed tag in `removed`.
- [ ] **Step 4:** Run tests; expected PASS. Commit: `git add -A Shared/Core/PromptAdapter.swift Tests/PromptAdapterTests.swift && git commit -m "Add PromptAdapter"`.

### Task 2: Categories

**Files:**
- Create: `Shared/Core/PromptCategory.swift`, `Tests/PromptCategoryTests.swift`
- Modify: `Shared/Core/PromptCatalog.swift` (add category-aware search overload)

**Interfaces:**
- Produces: `enum PromptCategory: String, CaseIterable, Identifiable { case portrait, landscape, anime, fantasy, scifi, architecture, animals, food; var id: String; var symbol: String (SF Symbol); var title: LocalizedStringKey; static func classify(_ text: String) -> Set<PromptCategory> }` and `PromptCatalog.search(_ query: String, includeMature: Bool, category: PromptCategory?, limit: Int) -> [CatalogPrompt]` (the existing 3-parameter `search` keeps working and equals `category: nil`).
- Consumes: `PromptCatalog`, `CatalogPrompt{id,text,isMature}`.

- [ ] **Step 1: Failing tests:** `classify("portrait of a woman, 85mm") == [.portrait]`; `classify("misty mountain landscape at sunrise").contains(.landscape)`; `classify("anime girl, manga style").contains(.anime)`; `classify("dragon in a castle").contains(.fantasy)`; `classify("cyberpunk city, spaceship, neon").contains(.scifi)`; `classify("gothic cathedral interior").contains(.architecture)`; `classify("a fox in the forest").contains(.animals)`; `classify("a plate of pasta").contains(.food)`; `classify("zzz")` is empty; word-boundary guard (`"catalog"` is not `.animals`); `testCategorySearchRespectsMatureToggle` (entries: mature portrait + clean portrait; `category: .portrait, includeMature: false` returns only the clean one); `testNilCategoryMatchesOldSearch`.
- [ ] **Step 2:** Run tests; expected FAIL.
- [ ] **Step 3: Implement** keyword sets per category (English, word-boundary, case-insensitive; precompute compiled regexes once), and the overload filtering by `classify` after the mature check. Localized titles `Portrait`, `Landscape`, `Anime`, `Fantasy`, `Sci-fi`, `Architecture`, `Animals`, `Food` need en+ar entries.
- [ ] **Step 4:** Run tests; expected PASS. Commit.

### Task 3: Browser integration (adapt, chips, use and generate)

**Files:**
- Modify: `Shared/Create/PromptBrowserView.swift`, `Shared/Core/AppSettings.swift` (`SettingsKey.adaptPrompts = "prompts.adapt"`), `Shared/Create/PromptCard.swift` (wire the new callback), `Shared/Localizable.xcstrings`
- Test: `Tests/PromptBrowserModelTests.swift`

**Interfaces:**
- Consumes: `PromptAdapter.adapt`, `PromptCategory`, `PromptCatalog.search(_:includeMature:category:limit:)`, `CreateSession.generate(count:)` / `canGenerate`, `PromptTokenCounter.count`.
- Produces: `PromptBrowserModel.category: PromptCategory?` (didSet refreshes), `PromptBrowserModel.adaptForSD15: Bool` (persisted under `SettingsKey.adaptPrompts`, default **true**), `PromptBrowserModel.textToUse(for: CatalogPrompt, tokenCount: ((String) -> Int?)?) -> (text: String, adapted: AdaptedPrompt?)` (returns the original when adapting is off or the adapted result is empty), and `PromptBrowserView.init(onUse: @escaping (String) -> Void, onUseAndGenerate: @escaping (String) -> Void)`.

- [ ] **Step 1: Failing tests:** `testAdaptDefaultsToTrueAndPersists`; `testTextToUseAdaptsWhenOn`; `testTextToUseReturnsOriginalWhenOff`; `testEmptyAdaptationFallsBackToOriginal`; `testCategoryFilterNarrowsResultsAndKeepsMatureOff`.
- [ ] **Step 2:** Run; expected FAIL.
- [ ] **Step 3: Implement** the model changes; in the view add a horizontally scrolling chip row (All + each category, selected state, uses `.environment(\.layoutDirection)` naturally), an "Adapt for SD 1.5" toggle beside the mature toggle, in `PromptDetailView` show the adapted text plus a "Removed N tags" line and the original expandable, and a second button "Use & generate" calling `onUseAndGenerate`. In `PromptCard`/`CreateView` wiring, `onUseAndGenerate` sets `session.prompt` then `Task { await session.generate() }` only when `session.canGenerate`; otherwise it just sets the prompt (the existing not-ready UI already explains why). Strings with en+ar: `Adapt for SD 1.5`, `Use & generate`, `Removed %lld tags`, `Original`, `All`.
- [ ] **Step 4:** Run macOS tests and the iOS build; expected PASS. Commit.

### Task 4: Visual verification (EN and AR)

**Files:**
- Create: `Tests/SnapshotTests.swift`; fixes in whatever views the images reveal.

**Interfaces:**
- Produces: `func renderPNG<V: View>(_ view: V, size: CGSize, locale: Locale, layoutDirection: LayoutDirection) -> Data?` test helper writing PNGs to the directory in env var `SNAPSHOT_DIR` (default: `NSTemporaryDirectory()/underss-snapshots`).

- [ ] **Step 1:** Write `SnapshotTests` that renders, for each of `en` LTR and `ar` RTL at 600×700: the prompt browser content (use an in-memory `PromptCatalog` of ~12 sample prompts including long text), `ModelsView`-level pieces that need no live generator if feasible, `WelcomeView`, and any self-contained cards (`StyleAndBaseCards`, `ShareCard`) the implementer can instantiate with default environments. Assert PNG data is non-empty and larger than 5 KB. Skip (XCTSkip with reason) any view that cannot be built without live singletons; list skipped views in the report.
- [ ] **Step 2:** Run with `SNAPSHOT_DIR=<scratch>/snaps`. **Read each PNG** (image viewing) and write down concrete problems: clipped text, controls not mirrored in Arabic, overlapping, untranslated English in the Arabic images, ellipsis on key labels.
- [ ] **Step 3:** Fix each real problem found (one small commit each); re-render and re-read the affected PNGs to confirm. Report the before/after in the report file with the PNG paths.
- [ ] **Step 4:** Run the full macOS tests and iOS build; expected PASS. Commit.

### Task 5: CI

**Files:**
- Create: `.github/workflows/ci.yml`

- [ ] **Step 1:** Workflow `CI` on `push` and `pull_request`: job `macos` on `macos-latest`: checkout; `brew install xcodegen`; `cd apple && scripts/generate-project.sh`; `xcodebuild -project Underss.xcodeproj -scheme UnderssMac -destination 'platform=macOS' test`; `xcodebuild -project Underss.xcodeproj -scheme UnderssiOS -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build`. Add `concurrency` cancel-in-progress and `timeout-minutes: 45`. No secrets.
- [ ] **Step 2:** Validate: `python3 -c "import yaml,sys; yaml.safe_load(open('.github/workflows/ci.yml'))"` succeeds, and run the same four commands locally (generate, test, iOS build) expecting success. State in the report that it has not run on GitHub.
- [ ] **Step 3:** Update `apple/README.md` (CI line, the new browser features: adapt, categories, use and generate) and commit.
