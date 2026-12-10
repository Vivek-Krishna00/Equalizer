# Product

<!-- impeccable:product-schema 1 -->

## Platform

macOS (native SwiftUI menu bar app; not one of web/ios/android — follow Apple's macOS HIG)

## Users
One person (the developer) listening on a Mac through built-in speakers, Bluetooth headphones and a Thunderbolt-connected DAC. They tweak sound occasionally and otherwise forget the app is running. Will be published on GitHub later, so other Mac listeners are a future audience.

## Product Purpose
System-wide equalizer: reshape the sound of every app on whichever output device is active, with profiles remembered per device and per app. Success: the right sound happens automatically, and adjusting it takes seconds from the menu bar.

## Positioning
No driver install: uses Core Audio process taps, so per-app EQ runs simultaneously (Music on one curve, Chrome on another) and costs zero CPU when everything is flat.

## Operating Context
Lives in the menu bar (no Dock icon). Quick changes happen in the menu bar popover while music plays; deeper editing (parametric bands, per-app/per-device assignment) happens in an editor window. Used in both light and dark system appearance.

## Capabilities and Constraints
- Graphic 10-band (32 Hz–16 kHz) and parametric (peak/low shelf/high shelf) on one band model; preamp.
- Built-in presets: Flat (locked), Bass Boost, Treble Boost, Vocal, Loudness.
- Must stay lightweight: tiny binary, no third-party dependencies, idle CPU 0%.
- Built with Swift command-line tools only (no Xcode); `@State` is aliased as `Local`.

## Brand Commitments
User asked for UI per Apple's design docs (HIG) and for it to feel "light". [inferred: light = visually clean and uncluttered, not a forced light theme.]

## Product Principles
- Native first: standard macOS controls and materials; the app should feel like part of the system.
- The curve is the product: what you hear should be visible at a glance.
- Glanceable popover, deep editor: never force the window for a common change.
- Invisible when idle.
