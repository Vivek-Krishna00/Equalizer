# Equalizer

A lightweight system-wide equalizer for macOS that lives in the menu bar.

- Works on any output device: built-in speakers, Bluetooth headphones, USB or Thunderbolt DACs.
- EQs audio from every app, including browsers, music and video players.
- Profiles can be saved **per output device** and **per app**. Per-app profiles run at the same time: Spotify on one profile, Chrome on another.
- Graphic 10-band mode and parametric mode: peak, shelf and low/high-cut filters, up to 32 bands, each switchable on and off.
- Per-app volume, master boost up to +12 dB with a limiter, and left/right balance.
- Live spectrum analyzer behind the EQ curve, and hold-to-compare (hear the sound without EQ).
- Built for learning: named frequency ranges, an explanation of whatever band you select, test tones, and a Learn page.
- Hearing reminders on headphones: break after long listening, warning after loud listening, daily and weekly listening time.
- Imports headphone corrections from [AutoEQ](https://autoeq.app) (EqualizerAPO ParametricEQ files).
- No driver or kernel extension. It uses Core Audio process taps (macOS 14.2+).

## Build

Needs the Swift 6 toolchain. The Xcode Command Line Tools are enough.

```sh
./build.sh install   # build, copy to /Applications and open
./build.sh dmg       # build Equalizer.dmg to share (drag-to-Applications installer)
```

The app icon is drawn in code: `swift tools/make-icon.swift Resources/AppIcon.icns`.

```sh
./build.sh          # builds and ad-hoc signs Equalizer.app
open Equalizer.app
swift test          # DSP checks
# Command Line Tools only (no Xcode)? point it at the testing plugin:
# swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

The first time a non-flat profile is active, macOS asks for permission to capture system audio. You can change it later in **System Settings › Privacy & Security › Screen & System Audio Recording**.

## How it works

For the current default output device, Equalizer creates one muted process tap for each app that has its own profile. A single "everything else" tap covers all other audio. Each tap passes through its own biquad EQ chain. The chains are mixed and played on the real device through a private aggregate device.

When every active profile is flat, or the toggle is off, the taps are removed and the app uses no CPU.

| File | What it does |
|------|--------------|
| `Sources/Equalizer/AudioEngine.swift` | Taps, aggregate device, IO callback, device and process listeners |
| `Sources/Equalizer/Biquad.swift` | RBJ filter math and the realtime EQ chain |
| `Sources/Equalizer/Model.swift` | Profiles and assignments, saved to `~/Library/Application Support/Equalizer/settings.json` |
| `Sources/Equalizer/Views.swift` | Menu bar popover and editor window |

## Known limits

- An ad-hoc signed build may ask for audio permission again after each rebuild. Sign with a Developer ID to avoid this.
- Only the default output device is processed. The EQ follows you when you switch devices.
- Protected (DRM) playback may not be capturable by taps.

## Troubleshooting

The audio engine logs device changes, rebuilds and recoveries to `~/Library/Logs/Equalizer.log` (capped at 1 MB).
