---
name: Equalizer
description: A native macOS menu bar equalizer where every profile is a pressed record with its own label colour.
colors:
  label-blue: "#007AFF"
  label-orange: "#FF9500"
  label-pink: "#FF2D55"
  label-purple: "#AF52DE"
  label-green: "#28CD41"
  label-teal: "#59ADC4"
  label-indigo: "#5856D6"
  label-red: "#FF3B30"
  label-mint: "#00C7BE"
  label-yellow: "#FFCC00"
  flat-graphite: "#8E8E93"
  control-background: "#FFFFFF"
typography:
  headline:
    fontFamily: "SF Pro Text, -apple-system, system-ui"
    fontSize: "13px"
    fontWeight: 700
  body:
    fontFamily: "SF Pro Text, -apple-system, system-ui"
    fontSize: "13px"
    fontWeight: 400
  callout:
    fontFamily: "SF Pro Text, -apple-system, system-ui"
    fontSize: "12px"
    fontWeight: 400
  subheadline:
    fontFamily: "SF Pro Text, -apple-system, system-ui"
    fontSize: "11px"
    fontWeight: 400
  caption:
    fontFamily: "SF Pro Text, -apple-system, system-ui"
    fontSize: "10px"
    fontWeight: 400
  readout:
    fontFamily: "SF Pro Text, -apple-system, system-ui"
    fontSize: "11px"
    fontWeight: 500
    fontFeature: "tnum"
  axis-label:
    fontFamily: "SF Pro Text, -apple-system, system-ui"
    fontSize: "10px"
    fontWeight: 400
    fontFeature: "tnum"
rounded:
  chip: "6px"
  plot: "8px"
spacing:
  xs: "2px"
  sm: "6px"
  md: "10px"
  lg: "12px"
  gutter: "16px"
  page: "24px"
components:
  profile-chip:
    typography: "{typography.callout}"
    rounded: "{rounded.chip}"
    padding: "5px 8px"
  profile-chip-current:
    backgroundColor: "{colors.label-blue}"
    typography: "{typography.callout}"
    rounded: "{rounded.chip}"
    padding: "5px 8px"
  eq-surface-compact:
    rounded: "{rounded.plot}"
    height: "132px"
  eq-surface-full:
    rounded: "{rounded.plot}"
    height: "300px"
  popover:
    width: "328px"
    padding: "{spacing.gutter}"
---

# Design System: Equalizer

## Overview

**Creative North Star: "The Pressed Record"**

Every profile is a record with its own label colour, and the curve is its groove. The app is otherwise pure macOS: system materials, SF Pro text styles, grouped Forms, a NavigationSplitView, a segmented control in the toolbar. The only invented object is the EQ surface, where the combined response curve and the band faders share one logarithmic frequency axis, so what you hear and what you drag are the same picture.

Density is light: the popover is a single glanceable column (header, curve, caption, chips, footer), and the editor puts the same surface at full size with aligned tabular columns beneath. Colour belongs to profiles and to nothing else; every ground is a neutral system colour that follows light and dark appearance.

**Key Characteristics:**
- One label colour per profile, drawn from the system palette by list position; Flat is neutral graphite.
- One frequency axis (20 Hz to 20 kHz, log) and one gain scale (±15 dB) everywhere the curve appears.
- Band stems inside the plot are the faders; fader length is the exact gain.
- Tabular numerals for every value: axis labels, readout, band grid, preamp.
- Standard HIG controls for everything that is not the curve.

## Colors

Neutral system grounds carrying one dynamic system accent per profile. Values below are the light-appearance sRGB of the SwiftUI system colours; the SwiftUI colour is canonical and adapts in dark mode.

### Primary
- **Label Palette** (`Color.blue`, `.orange`, `.pink`, `.purple`, `.green`, `.teal`, `.indigo`, `.red`, `.mint`, `.yellow`): assigned by `Store.tint(_:)` from the profile's list position (`palette[(i - 1) % 10]`, Flat occupying index 0), so neighbours never share a colour. The tint drives the curve stroke, curve fill, fader stems, knob rings, the selected-band readout, the selected row number in the band grid, the sidebar dot and the popover chip dot and current-chip fill.

### Neutral
- **Flat Graphite** (`Color.gray`): Flat's label and any unresolved profile. Flat reads as the neutral reference, never as a colour.
- **Control Background** (`NSColor.controlBackgroundColor`): fill inside each band knob, so knobs punch out of the curve in both appearances.
- **Primary Ink at low opacity** (`Color.primary.opacity(...)`): every structural line and ground on the plot (see Elevation & Depth), plus the chip hover wash (0.06).
- **Secondary** (`.foregroundStyle(.secondary)`): captions, axis labels, units, device subtitle, unselected band numbers.
- **Accent Colour** (`Color.accentColor`): only the current-output device icon in Output Devices, as standard macOS selection language.
- **Orange warning** (`.orange`): engine error label with `exclamationmark.triangle.fill`.

### Named Rules
**The Label Colour Rule.** A profile's tint appears only on things that belong to that profile: its curve, its faders, its readout, its dot, its current chip. Never on chrome, headers, buttons or grounds.

**The Graphite Flat Rule.** Flat is always `Color.gray`, regardless of position. It is the reference, not a record.

## Typography

**Display Font:** none; the app uses no display type.
**Body Font:** SF Pro via SwiftUI text styles (`.headline`, `.body`, `.callout`, `.subheadline`, `.caption`).
**Label/Mono Font:** SF Pro with `.monospacedDigit()` for all numbers.

**Character:** System text styles at macOS sizes, so the app reads as part of the OS. Numbers are tabular so values never shift as they change.

### Hierarchy
- **Headline** (`.headline`, 13pt bold): the popover title "Equalizer" only.
- **Body** (default, 13pt): editor rows, sidebar labels, band grid values.
- **Callout** (`.callout`, 12pt): profile chips (semibold when current), editor helper text, "Used by" line, lock notice, Devices footer.
- **Subheadline** (`.subheadline`, 11pt, secondary): device name under the popover title.
- **Caption** (`.caption`, 10pt, secondary): popover state caption, band grid column headers, "Current output".
- **Readout** (`.system(size: 11, weight: .medium).monospacedDigit()`, 10pt compact, tinted): selected band's "Hz  dB" readout drawn in the plot.
- **Axis Label** (`.system(size: 10).monospacedDigit()`, 9pt compact, secondary): frequency labels under the plot, dB labels at the plot's leading edge (full size only).

### Named Rules
**The Tabular Rule.** Every number on screen uses `.monospacedDigit()`. Gains are signed (`%+.1f dB`).

## Layout

**Popover:** fixed width 328pt, a single `VStack(spacing: 0)` with 16pt horizontal gutters. Header 14pt top / 12pt bottom; EQ surface 132pt tall; caption 6pt below it; profile chips in a two-column `LazyVGrid` with 6pt gaps and 12pt vertical padding; `Divider`; footer with 10pt vertical padding at `.controlSize(.small)`.

**Editor window:** `NavigationSplitView`, minimum 760×520pt. Sidebar column 180/200/260pt (min/ideal/max) with sections "Profiles" and "Routing", and a bottom bar of borderless +/− buttons (22×20pt hit frames, 8pt/6pt padding). Profile detail is a `ScrollView` with a 16pt-spaced `VStack` inside 24pt padding: EQ surface at 300pt, then the band grid (parametric) or helper text (graphic), preamp row (slider max 260pt, value 64pt trailing), divider, "Used by" line. Devices and Apps are `.formStyle(.grouped)` Forms of `LabeledContent` rows with a trailing profile picker.

**Band grid:** `Grid` with 14pt column and 6pt row spacing; fixed widths (band number 28pt, type picker 116pt, number fields 72pt plus a 20pt unit column). Columns never move.

## Elevation & Depth

Flat. Depth comes from system materials (popover, sidebar, grouped Form insets) and from tonal layers of primary ink on the plot. The app draws no shadows of its own.

### Named Rules
**The Ink Ladder Rule.** The plot is built from primary-ink opacities only: ground 0.035, frame hairline 0.08, decade verticals 0.05, ±6/±12 dB lines 0.06, the 0 dB line 0.16. Tint enters only with the sound itself: curve fill 0.14, stems 0.35 (0.7 when selected).

## Shapes

Soft rectangles and circles. The plot is a rounded rectangle (8pt) with a 1pt inset hairline; chips are 6pt rounded rectangles; profile marks are dots (7pt in chips, 8pt in the sidebar); band knobs are circles. Stems and the curve use round caps and joins.

## Components

### EQ Surface (signature)
The curve and faders on one picture.
- **Axis:** 20 Hz to 20 kHz logarithmic on x; ±15 dB on y with an 8pt vertical inset; grid at 0, ±6, ±12 dB and at 100 Hz, 1 kHz, 10 kHz. Identical scale in popover, editor and both modes.
- **Curve:** combined biquad response sampled every 2pt, filled to 0 dB at tint 0.14, stroked in tint at 2pt (1.75pt compact), round caps and joins.
- **Faders:** a 3pt round-capped stem from 0 dB to the exact gain, knob at the end: radius 6pt (4.5pt compact), control-background fill, tint ring 1.75pt (2.5pt selected).
- **Labels:** a label band of 18pt (14pt compact) under the plot. Graphic mode labels each band's frequency; parametric labels 20, 100, 1k, 10k, 20k. dB labels only at full size.
- **Interaction:** drag snaps gain to 0.5 dB (graphic ±12, parametric ±15 and also moves frequency); double-click resets the nearest band to 0; haptic `.alignment` on crossing 0 dB. Cursor is `resizeUpDown` in graphic, `openHand` in parametric.
- **Selected band:** stem 0.7 tint, heavier ring, and a tinted readout "Hz  dB" placed above a boost or below a cut, clamped inside the plot.
- **Off:** in the popover, the whole surface sits at 0.45 opacity and stops accepting input.
- **Locked (Flat):** not editable; the editor shows a lock notice and disables mode, preamp, band grid, reset and delete.

### Profile Chips
- **Style:** dot plus name in callout, 8pt/5pt padding, 6pt corners, plain button.
- **State:** current chip fills with its tint at 0.18 (the frontmatter names the tint; the fill is always that tint at 0.18 opacity) and goes semibold; hover adds a primary 0.06 wash; disabled with no output device.

### Buttons
Standard macOS only: `.bordered` small "Edit Profiles…", borderless gear `Menu` with hidden indicator, borderless +/− in the sidebar bar, borderless `minus.circle` remove-band in secondary, "Add Band" with `plus`.

### Inputs / Fields
- **Number fields:** standard `TextField` with numeric format, trailing-aligned tabular digits, 72pt wide, unit in secondary beside it; values clamp to range on commit.
- **Pickers:** standard menu pickers (filter type, profile routing); `.segmented` Graphic | Parametric in the toolbar's principal slot.
- **Switch:** `.toggleStyle(.switch)` for the master on/off in the popover header.

### Navigation
Sidebar `List` with selection; profiles labelled with their tint dot, routing rows with SF Symbols (`hifispeaker`, `square.grid.2x2`). Context menu offers Duplicate and Delete. The detail title is the renamable profile name (constant for Flat); profile actions live in an `ellipsis.circle` toolbar menu.

## Do's and Don'ts

### Do:
- **Do** take a profile's colour from `Store.tint(_:)`; never hard-code a tint per view.
- **Do** keep the EQ surface's axis and gain scale identical wherever it appears; only line weights, knob radius and label sizes change in compact.
- **Do** set every number with `.monospacedDigit()` and sign gains.
- **Do** use stock SwiftUI controls, text styles and system colours for everything that is not the curve.
- **Do** dim an inactive surface (0.45) rather than hiding it, so the shape of the sound stays visible.

### Don't:
- **Don't** put a profile tint on chrome, buttons, headers or backgrounds (The Label Colour Rule).
- **Don't** draw a separate slider bank beside the curve; the stems are the faders.
- **Don't** give Flat a palette colour.
- **Don't** add shadows or custom materials; depth is system materials plus the ink ladder.
