# AnyProgress

Three configurable Apple Health progress rings for iPhone, Apple Watch, and widgets, with 11 shapes and 18 named color palettes. The app preserves metric selection, goals, reversed progress, aggregation, tracking periods, gradients, glows, and color palettes.

The app called AnyRing, but Apple Review folks said after a while it's no longer allowed.

## Metric trends

On iPhone, open **Trends** in the bottom tab bar, or tap a metric in **Rings** to open its chart. Switching tabs keeps the selected grouping. All three charts appear in ring order. Choose **Days**, **Weeks**, or **Months** for all of them. Each page covers 14 days, 12 calendar weeks, or 12 calendar months. Use the arrows to browse older readings and **Latest** to return. Tap a bar to see its value. When the app refreshes the same date range, Trends keeps your selection.

Each period uses the ring’s aggregation and units, such as total steps or maximum HRV. Select a completed period to see the change from the preceding one when both have readings on the page. The current period is marked **so far**. Gaps mean Apple Health returned no readable samples for that period. Browsing history leaves your tracking period and goals unchanged.

## Appearance and progress

Choose a shape under **Visualization → Shape**. Rounded squares are the default; circles, squircles, capsules, triangles, diamonds, pentagons, hexagons, stars, hearts, and sharp squares are also available. The chosen shape persists and syncs to the Watch and widgets. The **Color Palettes** section previews each palette in the selected shape.

Rings sweep in on first appearance and animate health-value changes from their current displayed value. Returning to the dashboard keeps the rings in place. A display timeline redraws the stroke, gradient, and shaded tip together, then stops when the animation finishes. Gradients follow contour distance without segment seams; progress beyond 100% keeps a full ring with the tip advancing through another lap. Glow stays around the tube and tip, leaving the center clear. Reduce Motion and widget/palette previews show the final state immediately.

Circular Watch complications and Lock Screen accessories fit the chosen shape inside the system's circular mask, with room for strokes, tips, and glow. Square corners remain visible instead of being cropped by the circle.

Metric cards separate the current value from its goal, show whether higher or lower values advance progress, and label a nonzero starting value. Units use familiar symbols such as `ms`, `bpm`, `kcal`, and `steps`. On iPhone, pull down on the dashboard to refresh; health values also refresh automatically. There is no fixed refresh button or routine sync timestamp/status. Actionable Health and Watch guidance remains. The Watch keeps its existing refresh controls and confirmed-sync timestamp.

- [App architecture, Lock Screen widgets, and device checks](docs/APP.md)
- [CI and TestFlight delivery](ci/README.md)
