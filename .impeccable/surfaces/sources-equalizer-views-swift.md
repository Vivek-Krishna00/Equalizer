---
version: 1
slug: "sources-equalizer-views-swift"
primary_target: "Sources/Equalizer/Views.swift"
related_targets: []
---

# Surface: Equalizer menu bar popover + editor window

Mode: Operate (native macOS, HIG controls). Audience: one listener switching between speakers, AirPods and a TB DAC; quick changes in the popover, deep edits in the window.
Unattended decision: user said "you have freedom"; assigned direction built without a decision page.

## Direction contract
THESIS: Every profile is a pressed record with its own label colour, and the curve is its groove: one shared frequency axis carries the curve and the faders, so what you hear and what you drag are the same picture. Refuses the category default of a grey slider bank with a separate, unrelated graph.
OWN-WORLD: System materials and SF Pro throughout; each profile owns one label colour from the system palette (Flat is neutral graphite). That colour tints the curve fill, the fader fills, the sidebar dot and the popover chip, and nothing else. Neutral grounds, hairline grid, tabular numerals.
STORY: Glance at the popover, see the device and the shape of the sound, tap a different record (profile chip), nudge a fader, done. Open the editor to shape bands, route devices and apps.
FIRST VIEWPORT: Popover 320pt: header (title, device with transport icon, switch), curve hero 120pt with octave labels, band stems inside the plot are the faders, on the curve's exact columns, with the selected band's exact Hz/dB readout (PRODUCT.md: "the curve is the product"; user: "keep it light"), profile chips, footer (Edit Profiles…, gear menu). Editor: sidebar (Profiles with colour dots / Routing), detail = renamable title + Graphic|Parametric segmented in toolbar, large curve whose stems are the faders, band grid beneath in parametric mode, "Used by" line.
FORM: grounded candidate 3 of 7 (vinyl record label), seed:9966277437d36597
Raises: from botanical folio, identical scale on every plate (curve axes identical in popover, editor and parametric). From split-flap board, fixed columns that never move (band values set in aligned tabular columns). From labanotation, length is exact value (fader fill runs from 0 dB to the exact gain).
FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
