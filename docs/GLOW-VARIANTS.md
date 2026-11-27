# Glow variants — published 2.0 (51.1)

Approved source **0e3edfa2afb0860bf407c49dc4218f434d038f17**, based on **b09a0935e420d3d76950b5773b0fbbec9ca2e0bb**. Worktree: `/Users/tinyserve/Projects/anyring-glow-variants`, branch `fix/glow-variants`. No marketing-version, signing, entitlement, identifier or release-workflow changes.

## Publication — November 27, 2026

[Run 46067661295](https://github.com/ptmt/anyring/actions/runs/46067661295), attempt 1, succeeded on the exact approved source: validation **140736798463**, upload **140754294518**. Archive build **51.1**, marketing **2.0**. All four profiles validated and shipping targets signed; **ARCHIVE SUCCEEDED**, Apple **Uploaded package is processing. / Upload succeeded.** at **2026-11-27T21:55:35Z**, then **EXPORT SUCCEEDED**. Signing cleanup succeeded; zero GitHub artifacts. Apple processing completion and tester availability remain unverified; no App Review submission.

Normal non-force push and remote SHA read-back, exactly one explicit `publish=true` dispatch, no reruns or source changes. Push validation **46067654112** also succeeded and skipped upload. Hosted full Debug and targeted Release gates passed without weakening tests. Before publishing, all nine final source hashes and five actual xcresults were re-read; the existing matrix was reused rather than rerun. Fresh offline discovery **29/29**, shell syntax and diff checks passed. Concise receipt: `docs/evidence/glow-variants/publication-receipt.json`; scratch copy under `~/.hermes/cache/scratch/anyring-glow-variants/`. Checkout reported a nonblocking Node.js 20 deprecation warning.

## Diagnosis and design

The original native off/on test confirms that the setting reaches the renderer: changing only Ring 1 Outer Glow changes 75,601 pixels in the recorded ring-region comparison (maximum RGB-channel delta 38). Its single width-relative shadow is visible, not disconnected. Inspected phone and controlled renderer captures do not show a hard clipped halo. The pale-color/light-background case and the heavily reduced thumbnail pass look particularly quiet. This is a visual-strength/distribution improvement, not a claim that an unknown device-specific failure was reproduced or fixed.

Three new outer-glow styles share the existing opaque tube, gradient, cap geometry and contour:

- **Soft Bloom**: a restrained broad colored falloff plus a tighter edge lift. The broad radius is *smaller* than Classic; this is not simply increased blur.
- **Focused Rim**: one narrow, more concentrated halo, leaving the surrounding canvas cleaner.
- **Ambient**: a wider, lower-concentration falloff with a modest near-edge layer.

The existing Inner Glow and Outer Glow switches remain independent. One native **Glow Style** picker appears when Outer Glow is on. **Classic** retains the previous renderer; old configurations do not silently acquire a new style. No strength slider, new animation, decorative controls or overview layout changes.

Simplified previews/widgets use one bounded halo pass per ring; the phone uses at most two. New-style halos are omitted when `isLuminanceReduced` is true, without changing stored settings. This verifies a rendering policy, not physical Always-On power consumption or frame-rate performance. Legacy Classic rendering remains unchanged.

## Theme defaults: 13 of 18

Only an explicit built-in palette selection installs the new defaults. All enabled gradients keep the same hue and opacity, with starting RGB channels at 88% of the main color (a subtle 12% tonal change). Inner Glow defaults off.

| Default | Palettes |
| --- | --- |
| Soft Bloom + subtle gradient | Aurora, Ocean, Arctic, Berry, Lagoon, Candy |
| Focused Rim + subtle gradient | Forest, Citrus, Neon, Moss |
| Ambient + subtle gradient | Sunset, Ember, Golden Hour |
| Flat, both glow switches off | Graphite, Terracotta, Classic, Sea Glass, Rose Quartz |

Graphite, Terracotta and Classic remain matte/flat alternatives; very pale Sea Glass and Rose Quartz avoid a wash around their edges. These are explicit decorative exceptions, not a claim that every palette meets a numerical accessibility contrast standard. Metric text and accessibility information remain semantic and independent of ring hue. Custom gradients/colors and explicit off choices are never rewritten on load.

## Compatibility and scope

`glowStyle` is an additive optional field on `RingAppearance` and `RingSnapshot`. Missing means the original Classic renderer; old boolean fields retain exactly their values. Old-shape appearance archives round-trip byte-identically under sorted encoding. A legacy decoder ignores the additional field and retains its booleans; an old app cannot display a new effect and may discard unknown fields if it rewrites the record. Unknown future style names fall back to Classic rather than invalidating the configuration.

The style is carried through live snapshots, palette selection/equality, saved thumbnails, async widget snapshots and the existing configuration/sync codecs. New-style save → change palette → restore → cold launch and explicit Outer Glow off → cold launch are exercised natively. Model tests compare the complete remaining configuration against the original. Storage keys, migration paths, metric formulas, goals/baselines, source IDs, HealthKit queries, App Groups, privacy, Watch transport, all four shipping target IDs, compact ring/legend layout and information buttons are unchanged.

## Verification

Release, Xcode 27.2 / iOS 27.2, reused normal iPhone and SE simulators, serial execution with cloning/parallel testing disabled:

| Final result | Passing test identities | Parameter-expanded executions |
| --- | ---: | ---: |
| `final-small-light.xcresult` — all unit/render/widget tests, glow controls/save/restore/off/cold launch, maximum AX, status geometry, saved-selection geometry | 98 | 106 |
| `final-small-dark.xcresult` — glow flow, maximum AX, status geometry | 3 | 3 |
| `final-normal-dark.xcresult` — same | 3 | 3 |
| `final-normal-light.xcresult` — same plus saved-selection geometry and complete legacy save/source-change/restore/cold launch | 5 | 5 |
| `final-unit-detail.xcresult` — complete unit/render/widget rerun after extending only tests to 300pt detail and real UserDefaults cache read-back | 94 | 102 |

The four native matrix runs contain **117 passing executions**, zero failures/skips/runtime warnings. The final 102-execution unit rerun is additional repeated coverage, not 102 new unique tests. Production sources are identical across those final runs; the last test-only extension adds the 300pt raster cases and actual cache/date assertions. **29/29 offline tests** pass. The iOS Release build graph includes all four shipping targets, and a separate unsigned **AnyRingWatch Release watchOS-simulator build succeeded**, including its widget extension (`watch-release.log`). The known debugger-version lookup / unsigned HealthKit-entitlement diagnostics are not physical permission results.

New variants are distinct at 44, 160 and 300pt on light/dark backgrounds. Opaque tube/tip comparisons cover all 11 shapes, six near-zero/partial/full/extra-lap progress states and those three sizes; existing continuity, gradient, animation and complication-mask tests also pass. New-style production widget views render for circular, rectangular and small families, with privacy pixel equality across different progress values. Those images are **iOS ImageRenderer output**, including Watch-size cases, not live watchOS/Lock Screen captures. Reduced-luminance tests verify that each new halo renders identically to outer-glow off while preserving stored settings.

All **22** legacy Off/Outer/Inner/Both diagnostic sheets (11 shapes × two backgrounds) are pixel-identical to the untouched baseline. The controlled new-style sheets show a different distribution, not altered tube geometry: at 160pt on white, Focused Rim changes 19,433 pixels by more than one RGB level versus Off, Soft Bloom 60,436 and Ambient 90,957; corresponding maximum channel deltas are 45, 52 and 39. These are native-render comparisons, not image-applied effects or perceptual contrast scores.

Native tests assert stable metric/save-row frames between variants, existing ready/error/loading geometry, full style-control bounds and minimum 44pt control height at maximum AX. Inspected normal/SE light/dark screenshots retain rings left, readings right, neutral period controls and all information buttons; the maximum AX menu wraps its complete value without reducing the font. The native new-style flow actually saves Ambient, changes the palette, restores the selected full setup, cold-launches, turns Outer Glow off and cold-launches again. Legacy complete settings restoration and existing saved-selection geometry pass separately.

## Preview files

Unmodified PNGs are in `docs/evidence/glow-variants/`:

- `baseline-off-overview.png`, `baseline-on-overview.png`: original native behavior, same settings apart from Ring 1 Outer Glow.
- `variants-160-light.png`, `variants-160-dark.png`: same-configuration Off / Classic / Soft Bloom / Focused Rim / Ambient, rendered by production SwiftUI on iOS. Equivalent 44pt and 300pt sheets are included.
- `final-normal-light-soft-bloom-overview.png`, `final-normal-dark-soft-bloom-overview.png`: suggested user previews. Matching `focused-rim` and `ambient` images isolate the outer ring's style; other rings remain Soft Bloom.
- Matching `final-small-light-*` / `final-small-dark-*` overview, controls, saved restoration, explicit off and AX images.
- `glow-*-synthetic-widget.png`: production widget rendering fixtures, not actual hosted widgets.
- Parsed final summaries, source receipts and numeric pixel-comparison receipts accompany the images.

Original `/Users/tinyserve/Projects/anyring` exact 13-entry dirty status, all 13 file hashes, HEAD and index bytes were verified unchanged. No KeineMagie source or another worktree was edited. The two borrowed devices were restored to normal dark / SE light and read back **Shutdown**. No device was created, cloned, erased or deleted; no paired Watch was touched. The preview stage performed no push or upload; the subsequently authorized publication is recorded above. No paid AI operation occurred.

The retained RED runs catch missing style serialization, identical variant rasters, old palette defaults, dropped style propagation, absent native picker and absent reduced-luminance suppression. Two initial test compile mistakes were corrected before their RED execution (existential source cast; read-only contrast environment). An initial opaque-core probe incorrectly included translucent subpixel square endpoints: the corrected test measures actual alpha and retains the same channel-difference tolerance, requiring opaque sample coverage. Production endpoint geometry was not changed to satisfy that test.

Full logs, xcresults, pre-change captures, controlled pixel comparisons, scripts and source receipt: `/Users/tinyserve/.hermes/cache/scratch/anyring-glow-variants/`. Test data is explicitly synthetic. No physical HealthKit, real Watch synchronization, actual Lock Screen installation or physical energy/performance claim is made.
