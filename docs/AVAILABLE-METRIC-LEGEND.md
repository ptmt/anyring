# Available metric legend — published 2.0 (53.1)

## Publication

User explicitly authorized publication on November 30, 2026. Independent review passed; exact source `9cac4d44dab91b4643bf9aa8800064f9ec0c321b` was uploaded once in CI `46455434049`, upload job `142001630824`. Apple **Upload succeeded** at **2026-11-30T16:33:45Z**, build **53.1**, marketing **2.0**. Processing completion/tester availability remain unverified. See `ci/RELEASE.md` and `docs/evidence/available-legend/publication-receipt.json`. The following scope/verification records describe the original pre-publication checkpoint; its former review/authorization gate is superseded by this receipt and the independent review.

## Scope

Based on freshly fetched `origin/main` `e916863c1b76b5ed64170a008f982c6d9efca1e0`, following published source `0e3edfa2afb0860bf407c49dc4218f434d038f17` / 2.0 (51.1). Isolated branch `fix/available-metric-legend`, worktree `/Users/tinyserve/Projects/anyring-available-legend`. No push, TestFlight dispatch or publication.

The latest request supersedes the always-present information-column contract in `METRIC-INFORMATION.md`:

- Available finite, nonzero readings without an error have no information button. The entire 44pt column disappears. Below-goal HRV still qualifies; this is availability, not goal attainment or a clinical classification.
- Actual zero, missing/loading-without-a-reading, nonfinite values and errors retain information. An error with a retained nonzero reading remains actionable. Refreshing a retained valid reading alone does not add an icon.
- The predicate uses the raw reading, not display text: a positive 0.001 displayed as `0` does **not** count as an actual zero. No threshold/epsilon is introduced.
- Measured zero still displays `0`; unknown/no-samples still displays `—`. Existing diagnostics, source, period, Health link and no-extra-query sheet actions remain.
- The sheet presenter lives outside the conditional button, so recovery while details are open does not dismiss the sheet. Dismissal targets the button only while it exists.

Removing the column alone fits `12.891,2 / 15.000 steps` in one line on iPhone 17 at ordinary text size. No ring resizing, font reduction, clipping, new line limit, number rounding, aggregation or target change was required. Existing narrow-width wrapping and accessibility current/target-line fallback remain. Other source identities, all four bundle IDs, App Group, configuration/preset persistence, glow/theme/off settings, Watch and widget presentation are unchanged.

## Verification

The new native UI regression failed against the old always-present button presentation: all three icons remained and the steps summary occupied 55.33pt instead of the allowed 40pt two-line name-plus-reading summary. Before/after use identical explicitly synthetic values: HRV 36.5/100 ms, steps 12891.2/15000, heart rate 52/42 bpm. No personal Health data was used.

The raw-availability source test also failed before the new predicate existed, then passed with real Foundation formatting. Offline baseline: 29 passed; candidate: 30 passed. Native integration tests cover initial pending, no samples (the model's missing-data representation, not an optional numeric zero), exact zero, positive below goal, positive formatted zero, and an error retaining a previous positive reading.

The old maximum-text test assumed ready/error rows always retained equal width and height. That assertion correctly failed after releasing the column. It was replaced by separate contracts: diagnostic states retain stable geometry; available rows must be fully in bounds with no information controls, using the existing accessible multiline fallback. This is a deliberate contract change, not a claim of identical ready/error geometry.

Final native Release matrix (Xcode 27.2 / iOS 27.2):

| Result | Passed test identities | Failures/skips |
| --- | ---: | ---: |
| iPhone 17 light | 101 (all unit/widget/render tests + six relevant UI tests) | 0 / 0 |
| iPhone 17 dark | 6 | 0 / 0 |
| iPhone SE 3 light | 6 | 0 / 0 |
| iPhone SE 3 dark | 6 | 0 / 0 |

119 passing test identities across these runs, 127 executions when parameterized unit cases are counted. All final summaries have no runtime warnings. Build output retains the existing skipped App Intents metadata warning and unsigned-simulator HealthKit entitlement log; synthetic success does not establish physical Health authorization.

All three locale formats (`en_US`, `de_DE`, `ru_RU`) were captured and visually inspected in both appearances on both phones. Existing interface labels remain English; no new translation claim is made. The three ordinary-size iPhone 17 readings fit one line each. SE retains readable two-line wrapping for the long step reading, with no clipping or shrinkage. Maximum Dynamic Type step captures were inspected on all four configurations; each target metric is explicitly scrolled fully into view before capture. Zero/missing and native sheet examples were also inspected.

`docs/evidence/available-legend/` retains 31 unmodified native PNGs (12 ordinary available screenshots, four maximum-text step captures, four zero, four missing, four missing sheets, three baseline locale captures), their original attachment paths/dimensions/SHA-256 values, final summaries, RED summary, offline logs and exact tested-source hashes. Recommended before/after preview: `baseline-normal-dark-de_DE.png` versus `final-normal-dark-de.png`; light preview: `final-normal-light-de.png`.

Scratch retains all original xcresults, logs, attachment manifests, the sequential runner, RED evidence and the initial failed transitional run at `/Users/tinyserve/.hermes/cache/scratch/ap-legend/`. Final sources were hash-verified after testing. Static added-line security scan and `git diff --check` pass.

## Boundaries

Only existing iPhone 17 (`93E1113F-6736-4CCB-827D-0E2F1C3876EA`) and SE 3 (`56A70197-59DE-4410-9E76-25272244E9C8`) were reused serially, with parallel testing/cloning disabled. Both were restored to their previously documented dark/light settings respectively and read back Shutdown; no Xcode test process remained. No simulator creation, deletion, erase or other app/worktree changes. Synthetic fixtures are explicit, simulator-only and excluded from device builds.

The original `/Users/tinyserve/Projects/anyring` preserves its exact initial dirty status and all 13 dirty-file SHA-256 hashes, HEAD `2552ee52e2339f00828e82615aaa63903af4cede` and historical index SHA-256 `9ee10522452e120287eb650fd65f92e97b075cf26f6d34beafe6594a368e1472`; see `original-preservation.json`. No stash/reset or concurrent-work overwrite. Remote `main` was read back unchanged at `e916863c1b76b5ed64170a008f982c6d9efca1e0` after testing.

Independent parent-agent code review remains a handoff gate: this delegated tool surface has no further delegation tool, and no extra paid/model calls were made. Local checks and visual inspection are not represented as an independent review. No publication is authorized by this request.
