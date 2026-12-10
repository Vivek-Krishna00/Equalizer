import AppKit
import SwiftUI

// MARK: - What each part of the spectrum is

struct Region: Identifiable {
    let name: String
    let range: ClosedRange<Double>
    let example: Double // a tone that represents it
    let what: String, boost: String, cut: String
    var id: String { name }

    static let all = [
        Region(name: "Sub-bass", range: 20...60, example: 40,
               what: "Felt more than heard: the rumble under film scores, deep synths and kick drums. Laptop speakers can't play it at all.",
               boost: "More weight and rumble on headphones. Too much eats loudness and gets boomy.",
               cut: "Removes rumble. Helps small speakers that distort trying to play it."),
        Region(name: "Bass", range: 60...250, example: 100,
               what: "The body of kick drum and bass guitar, and the warmth of male voices.",
               boost: "Fuller, punchier, warmer. Too much sounds boomy and covers the vocals.",
               cut: "Thinner and leaner, but clearer if the bass was overpowering."),
        Region(name: "Low mids", range: 250...500, example: 350,
               what: "The body of voices, guitars and piano. Also where \"mud\" and \"boxiness\" live.",
               boost: "Thicker and warmer. Too much sounds muddy, like listening through a cardboard box.",
               cut: "A small cut here is the classic fix for muddy, crowded sound."),
        Region(name: "Mids", range: 500...2000, example: 1000,
               what: "The core of almost every instrument and voice. Phone calls are mostly this range.",
               boost: "Instruments step forward. Too much sounds honky or nasal.",
               cut: "A \"scooped\" sound: big and distant, but vocals sink back."),
        Region(name: "Upper mids", range: 2000...4000, example: 3000,
               what: "Your ears are most sensitive here. Speech clarity and the attack of guitars and snares.",
               boost: "Clearer, more present speech. A little goes a long way: too much is harsh and tiring.",
               cut: "Smoother and softer; helps bright, shouty recordings."),
        Region(name: "Presence", range: 4000...6000, example: 5000,
               what: "Definition and bite. The start of \"s\" and \"t\" sounds.",
               boost: "More detail and edge. Too much makes \"s\" sounds sharp (sibilance).",
               cut: "Tames sibilance and harshness, at the cost of some detail."),
        Region(name: "Air", range: 6000...20000, example: 12000,
               what: "Cymbals, breath, sparkle and space. Hearing above about 15 kHz fades with age.",
               boost: "Sparkle and openness. Too much sounds hissy and brittle.",
               cut: "Darker and smoother; hides hiss in old recordings."),
    ]

    static func of(_ freq: Double) -> Region { all.first { freq < $0.range.upperBound } ?? all[all.count - 1] }
}

extension FilterType {
    var explanation: String {
        switch self {
        case .peak: "A hill (or dip) centred on its frequency. Q sets how wide the hill is."
        case .lowShelf: "Raises or lowers everything below its frequency evenly, like a bass knob."
        case .highShelf: "Raises or lowers everything above its frequency evenly, like a treble knob."
        case .lowCut: "Removes everything below its frequency (also called high-pass). Gain doesn't apply."
        case .highCut: "Removes everything above its frequency (also called low-pass). Gain doesn't apply."
        }
    }
}

/// How wide a Q is, in octaves (one octave = double the frequency), for a peak.
func octaves(q: Double) -> Double { 2 / log(2) * asinh(1 / (2 * q)) }

// MARK: - Press-and-hold controls

/// Does something while held: hear a tone, or the original sound. VoiceOver gets a 2-second press.
struct HoldButton<Label: View>: View {
    let action: (Bool) -> Void
    @ViewBuilder let label: Label
    @Local private var down = false

    var body: some View {
        label
            .font(.callout)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(down ? Color.accentColor.opacity(0.3) : Color.primary.opacity(0.07), in: .capsule)
            .contentShape(.capsule)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !down { down = true; action(true) } }
                .onEnded { _ in down = false; action(false) })
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                action(true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { action(false) }
            }
    }
}

struct ToneButton: View {
    let freq: Double
    var title: String? = nil
    var body: some View {
        HoldButton { $0 ? Tone.shared.play(freq) : Tone.shared.stop() } label: {
            Label(title ?? "Hear \(EQSurface.hz(freq)) Hz", systemImage: "waveform")
        }
        .help("Hold to play a pure \(EQSurface.hz(freq)) Hz tone")
    }
}

struct CompareButton: View {
    let engine: AudioEngine
    var body: some View {
        HoldButton { engine.bypass = $0 } label: { Label("Hold to Compare", systemImage: "ear") }
            .help("Hold to hear the sound without EQ. Volumes, boost and balance stay as they are.")
    }
}

/// Lights up when the limiter is turning loud moments down.
struct LimiterLight: View {
    let engine: AudioEngine
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let r = engine.running ? Float(bitPattern: engine.master.reduction.load(ordering: .relaxed)) : 0
            let db = -20 * log10(max(1 - r, 0.0001))
            HStack(spacing: 4) {
                Circle().fill(db > 0.5 ? Color.orange : Color.secondary.opacity(0.3)).frame(width: 6, height: 6)
                Text(db > 0.5 ? String(format: "Limiting %.0f dB", db) : "Limiter").monospacedDigit()
            }
            .font(.caption).foregroundStyle(.secondary)
            .help("Boost raises everything. The limiter turns down only the loudest moments so they never crackle. If it's lit all the time, lower the boost.")
        }
    }
}

// MARK: - The selected band, explained

struct BandExplainer: View {
    @Binding var band: Band
    let index: Int
    let tint: Color
    let editable: Bool

    var body: some View {
        let region = Region.of(band.freq)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(tint).frame(width: 8, height: 8)
                Text("Band \(index + 1): \(band.type.label) at \(EQSurface.hz(band.freq)) Hz").font(.headline)
                Text(region.name).font(.caption.weight(.medium))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(tint.opacity(0.15), in: .capsule)
                Spacer()
                Toggle("On", isOn: $band.enabled).toggleStyle(.switch).controlSize(.mini).disabled(!editable)
                    .help("Switch this band off to hear what it was doing")
                ToneButton(freq: band.freq)
            }
            Text(region.what).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow { Text("Boost").foregroundStyle(.secondary); Text(region.boost) }
                GridRow { Text("Cut").foregroundStyle(.secondary); Text(region.cut) }
                GridRow { Text(band.type.label).foregroundStyle(.secondary); Text(band.type.explanation) }
                if band.type == .peak {
                    GridRow {
                        Text("Q \(band.q, specifier: "%.2f")").foregroundStyle(.secondary).monospacedDigit()
                        Text("About \(octaves(q: band.q), specifier: "%.1f") octaves wide. Low Q (under 1) is broad and natural; high Q (over 4) is narrow, for fixing one ringing note.")
                    }
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(Color.primary.opacity(0.035), in: .rect(cornerRadius: 10))
    }
}

// MARK: - Headphone correction (AutoEQ / EqualizerAPO ParametricEQ.txt)

extension Profile {
    /// Parses "Preamp: -6.4 dB" and "Filter 1: ON PK Fc 105 Hz Gain 2.8 dB Q 0.70" lines.
    static func importParametric(_ text: String, name: String) -> Profile? {
        var p = Profile(name: name, parametric: true, bands: [])
        let types: [String: FilterType] = ["PK": .peak, "PEQ": .peak, "LS": .lowShelf, "LSC": .lowShelf, "HS": .highShelf,
                                           "HSC": .highShelf, "HP": .lowCut, "HPQ": .lowCut, "LP": .highCut, "LPQ": .highCut]
        func number(after key: String, in words: [Substring]) -> Double? {
            words.firstIndex { $0.caseInsensitiveCompare(key) == .orderedSame }.flatMap { $0 + 1 < words.count ? Double(words[$0 + 1]) : nil }
        }
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == ":" })
            guard let first = words.first?.lowercased() else { continue }
            if first == "preamp", words.count > 1, let db = Double(words[1]) { p.preamp = db }
            guard first == "filter", words.contains(where: { $0 == "ON" }),
                  let type = words.lazy.compactMap({ types[String($0)] }).first,
                  let fc = number(after: "Fc", in: words) else { continue }
            p.bands.append(Band(type: type, freq: fc, gain: number(after: "Gain", in: words) ?? 0,
                                q: number(after: "Q", in: words) ?? 0.707))
        }
        return p.bands.isEmpty ? nil : Profile(id: p.id, name: p.name, preamp: p.preamp, parametric: true,
                                                bands: Array(p.bands.prefix(EQChain.maxBands)))
    }
}

@MainActor
func importCorrection(into store: Store) -> UUID? {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.plainText]
    panel.message = "Choose a ParametricEQ.txt file from autoeq.app"
    guard panel.runModal() == .OK, let url = panel.url, let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
    let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: " ParametricEQ", with: "")
    guard let p = Profile.importParametric(text, name: name) else {
        let alert = NSAlert()
        alert.messageText = "That file has no EQ filters"
        alert.informativeText = "On autoeq.app, choose your headphones, pick the \"EqualizerAPO ParametricEQ\" format and download it."
        alert.runModal()
        return nil
    }
    store.settings.profiles.append(p)
    return p.id
}

// MARK: - Learn page

struct LearnView: View {
    let store: Store
    let engine: AudioEngine
    let open: (UUID) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("How sound is shaped").font(.title2.bold())
                    Text("An equalizer turns ranges of frequencies up or down. Low frequencies are bass, high ones are treble. Every slider and knob in this app does that to one part of the range.")
                        .foregroundStyle(.secondary)
                }

                topic("1. Hear the ranges", "Hold a button to play a pure tone from each range. Try them on headphones and on your speakers: small speakers can't play the lowest ones at all.") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Region.all) { r in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                ToneButton(freq: r.example).frame(width: 140, alignment: .leading)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(r.name) · \(EQSurface.hz(r.range.lowerBound))–\(EQSurface.hz(r.range.upperBound)) Hz").font(.callout.weight(.medium))
                                    Text(r.what).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }

                topic("2. Test the top of your hearing", "Hold each one. Where it goes silent is the top of your range. Most adults stop somewhere between 14 and 17 kHz; there's no point boosting above that.") {
                    HStack(spacing: 8) { ForEach([8000.0, 10000, 12000, 14000, 15000, 16000, 17000, 18000], id: \.self) { ToneButton(freq: $0, title: EQSurface.hz($0)) } }
                }

                topic("3. Always compare", "Your ears adjust within seconds, and louder always sounds better. Hold Compare to hear the sound without EQ. If one version is louder, use Preamp until they match, then judge the tone.") {
                    CompareButton(engine: engine)
                }

                topic("4. Find a problem frequency", "The way sound engineers do it: in a parametric profile, set a band to Peak, +9 dB, Q 4. Play music and drag it slowly left and right. Where it sounds the worst is a problem spot. Leave it there and pull it down to −3 dB.") {
                    EmptyView()
                }

                topic("5. Words you'll see", nil) {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 8) {
                        term("Gain", "How much a band raises (+) or lowers (−) its range, in decibels. +6 dB sounds about one and a half times as loud; +10 dB about twice.")
                        term("Q", "How wide a band is. Low Q is a gentle, broad hill; high Q a narrow spike.")
                        ForEach(FilterType.allCases) { t in term(t.label, t.explanation) }
                        term("Preamp", "Turns the whole profile down before the bands. Boosting can push loud moments past the maximum and make them crackle (clipping). Lower the preamp by about your biggest boost.")
                        term("Boost & limiter", "Boost raises everything for quiet videos. The limiter turns down only the loudest peaks so nothing crackles. Use it lightly: it squashes the difference between loud and quiet.")
                        term("Reverb", "The echoes a room adds after a sound. Small rooms decay fast; halls and churches ring for seconds. Most music already has reverb mixed in, so a little goes a long way. Bright rooms keep the echoes' treble, dark ones soften it.")
                        term("Balance", "Moves sound between left and right. Handy if one ear hears less, or one earbud is weaker.")
                        term("Analyzer", "The grey shape behind the curve is what's playing right now. Taller means louder at that frequency.")
                    }
                    .font(.callout)
                }

                topic("6. Correct your headphones", "No headphone is neutral: each model has its own peaks and dips. AutoEQ measures thousands of models and publishes a correction for each. Find yours, download the \"EqualizerAPO ParametricEQ\" file, and import it. Then assign it to your headphones under Output Devices.") {
                    HStack(spacing: 10) {
                        Button("Open autoeq.app") { NSWorkspace.shared.open(URL(string: "https://autoeq.app")!) }
                        Button("Import Correction File…") { if let id = importCorrection(into: store) { open(id) } }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 720, alignment: .leading)
        }
        .navigationTitle("Learn")
    }

    private func topic(_ title: String, _ body: String?, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            if let body { Text(body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            content()
        }
    }

    private func term(_ word: String, _ meaning: String) -> some View {
        GridRow {
            Text(word).fontWeight(.medium)
            Text(meaning).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Reverb starting points: how big the room is and how much its surfaces soak up treble.
struct Room: Identifiable, Hashable {
    /// `mix` is how much of the room a preset starts with; bigger spaces are heard more.
    let name: String, size: Double, damping: Double, mix: Double, about: String
    var id: String { name }

    static let all = [
        Room(name: "Small Room", size: 0.3, damping: 0.6, mix: 0.12, about: "A furnished room: short, soft echoes that add closeness."),
        Room(name: "Studio", size: 0.55, damping: 0.5, mix: 0.2, about: "A treated live room: a touch of space without washing things out."),
        Room(name: "Hall", size: 0.8, damping: 0.35, mix: 0.3, about: "A concert hall: long, smooth decay. Great for orchestral and acoustic music."),
        Room(name: "Cathedral", size: 0.95, damping: 0.15, mix: 0.42, about: "Stone and glass: bright echoes that ring for seconds."),
    ]
    static let maxMix = 0.6

    static func matching(_ s: Settings) -> Room? {
        all.first { abs($0.size - s.reverbRoom) < 0.01 && abs($0.damping - s.reverbDamp) < 0.01 }
    }
}

extension Settings {
    /// What the reverb picker shows: Off, a room, or Custom once the room was changed some other way.
    var reverbChoice: String { reverbMix == 0 ? "Off" : Room.matching(self)?.name ?? "Custom" }

    /// Picking a room sets its character and its usual amount; the slider then fine-tunes the amount.
    mutating func chooseReverb(_ name: String) {
        if name == "Off" { reverbMix = 0; return }
        guard let r = Room.all.first(where: { $0.name == name }) else { return }
        (reverbRoom, reverbDamp, reverbMix) = (r.size, r.damping, r.mix)
    }
}
