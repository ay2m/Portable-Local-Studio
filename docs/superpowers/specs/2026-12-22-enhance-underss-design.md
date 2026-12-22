# Enhance Underss: Design

Status: approved by the user ("all", on the proposed list; item 4 dropped after the feasibility check below).

## Intent
Make the bundled prompt library actually useful with the app's SD 1.5-family models, prove the UI works in English and Arabic (RTL), and add CI.

## Scope
1. **Prompt library:** (a) "Adapt for SD 1.5": strip Pony/SDXL tags (`score_*`, `source_*`, `rating_*`, `BREAK`), unwrap weight syntax (`((x:1.5))`, `(x:1.2)` to `x`), drop `<lora:...>` tags, dedupe, and trim to the 75-token limit. (b) Category filters (Portrait, Landscape, Anime, Fantasy, Sci-fi, Architecture, Animals, Food) as chips in the browser. (c) "Use and generate": use the prompt and start generation with the loaded model.
2. **Visual verification:** render key views to PNG in tests via `ImageRenderer`, in English LTR and Arabic RTL; inspect and fix layout, clipping and mirroring problems.
3. **CI:** GitHub Actions workflow that regenerates the project, runs the macOS tests, and builds both targets without signing.

## Dropped
4. **LoRA support.** `Models/mossimage_lora_ala_1600_steps.safetensors` was trained for MOSS-Image (tensors `diffusion_model.layers.N.proj.*`, `ss_base_model_version: MOSS-Image`), not Stable Diffusion. It cannot apply to any model this app runs, so there is nothing to convert.

## Non-goals
Redesigning the app; changing the mature filter's strictness; touching `app/` (the cross-platform studio) or `Models/`.

## Anti-goals
Adapting must never mutate the stored catalog text; the original prompt stays viewable. Category chips must not bypass the mature filter. CI must not require secrets or signing.

## Constraints
`project.yml` is the source of truth. Every user-visible string needs en and ar. iOS 17 / macOS 14. Offline.

## Approaches considered
Adapt in the catalog at parse time (rejected: loses the original and bloats memory); adapt at use time via a pure `PromptAdapter` (chosen). Categories by keyword classification at query time (chosen) versus a pre-tagged dataset (rejected: no source of tags).
