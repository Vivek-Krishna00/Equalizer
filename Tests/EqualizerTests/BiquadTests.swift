import Foundation
import Testing
@testable import Equalizer

@Test func zeroGainIsIdentity() {
    for type in FilterType.allCases where type.usesGain {
        let c = Coeffs(Band(type: type, freq: 1000, gain: 0), sampleRate: 48000)
        #expect(abs(c.b0 - 1) < 1e-9 && abs(c.b1 - c.a1) < 1e-9 && abs(c.b2 - c.a2) < 1e-9)
    }
}

@Test func peakHitsTargetGain() {
    let c = Coeffs(Band(freq: 1000, gain: 6), sampleRate: 48000)
    #expect(abs(c.magnitudeDB(at: 1000, sampleRate: 48000) - 6) < 0.01)
    #expect(abs(c.magnitudeDB(at: 20, sampleRate: 48000)) < 0.1)
}

@Test func shelvesHitTargetGain() {
    let lo = Coeffs(Band(type: .lowShelf, freq: 200, gain: 8, q: 0.7), sampleRate: 48000)
    #expect(abs(lo.magnitudeDB(at: 20, sampleRate: 48000) - 8) < 0.2)
    let hi = Coeffs(Band(type: .highShelf, freq: 4000, gain: -5, q: 0.7), sampleRate: 48000)
    #expect(abs(hi.magnitudeDB(at: 20000, sampleRate: 48000) + 5) < 0.3)
}

@Test func chainAppliesPreampAndFilters() {
    let chain = EQChain()
    var p = Profile.graphic("t", Array(repeating: 0, count: 10), preamp: -6.0206)
    chain.update(p, sampleRate: 48000)
    let input: [Float] = [1, 1, 1, 1]
    var out: [Float] = [0, 0, 0, 0]
    chain.process(input, frames: 2, into: &out, outCh: 2)
    #expect(out.allSatisfy { abs($0 - 0.5) < 1e-3 })

    // DC through a +12 dB low shelf should come out near 4x once settled.
    p = Profile(name: "s", bands: [Band(type: .lowShelf, freq: 1000, gain: 12.04, q: 0.7)])
    chain.update(p, sampleRate: 48000)
    let dc = [Float](repeating: 1, count: 2 * 48000)
    var o = [Float](repeating: 0, count: 2 * 48000)
    chain.process(dc, frames: 48000, into: &o, outCh: 2)
    #expect(abs(o.last! - 4) < 0.05)
}

@Test func oldSettingsFileStillLoads() throws {
    // Written by a version before per-app volume existed.
    var old = Settings()
    old.enabled = false
    old.appProfiles["com.apple.Music"] = Profile.flatID
    var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
    json.removeValue(forKey: "appVolumes")
    let loaded = try JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(loaded.enabled == false)
    #expect(loaded.profiles.count == old.profiles.count)
    #expect(loaded.appProfiles["com.apple.Music"] == Profile.flatID)
    #expect(loaded.appVolumes.isEmpty)
}

@Test func volumeScalesOutput() {
    let chain = EQChain()
    chain.update(Profile.presets[0], sampleRate: 48000, volume: 0.25)
    var out: [Float] = [0, 0]
    chain.process([1, 1], frames: 1, into: &out, outCh: 2)
    #expect(out.allSatisfy { abs($0 - 0.25) < 1e-6 })
}

@Test func resetRestoresPresetOrFlat() {
    var bass = Profile.presets[1]          // built-in: back to its own shape
    bass.bands[0].gain = -9; bass.preamp = 3
    #expect(!bass.isOriginal)
    bass.reset()
    #expect(bass.isOriginal && bass.bands[0].gain == 6 && bass.preamp == -6)

    var mine = Profile.presets[1]; mine.name = "Mine"  // custom: back to flat
    mine.reset()
    #expect(mine.isFlat && mine.isOriginal)
}

@Test func cutsAndDisabledBands() {
    let fs = 48000.0
    let lowCut = Coeffs(Band(type: .lowCut, freq: 100, q: 0.707), sampleRate: fs)
    #expect(lowCut.magnitudeDB(at: 20, sampleRate: fs) < -20)       // removes rumble
    #expect(abs(lowCut.magnitudeDB(at: 2000, sampleRate: fs)) < 0.1) // leaves the rest
    let highCut = Coeffs(Band(type: .highCut, freq: 5000, q: 0.707), sampleRate: fs)
    #expect(highCut.magnitudeDB(at: 18000, sampleRate: fs) < -15)
    var off = Band(freq: 1000, gain: 9); off.enabled = false
    #expect(!off.isActive && Band(type: .lowCut, freq: 80).isActive)  // a cut counts even at 0 dB
}

@Test func limiterNeverClipsBoostedAudio() {
    let m = Master()
    m.update(boostDB: 12, balance: 0, sampleRate: 48000)
    var buf = (0..<4800).flatMap { i -> [Float] in let v = Float(sin(Double(i) * 0.05)) * 0.9; return [v, v] }
    m.process(&buf, frames: 4800, ch: 2)
    #expect(buf.allSatisfy { abs($0) <= 0.97 + 1e-4 })
    #expect(Float(bitPattern: m.reduction.load(ordering: .relaxed)) > 0.5)
}

@Test func balanceFadesOneSide() {
    let m = Master()
    m.update(boostDB: 0, balance: -1, sampleRate: 48000) // all the way left
    var buf: [Float] = [0.5, 0.5]
    m.process(&buf, frames: 1, ch: 2)
    #expect(buf[0] == 0.5 && buf[1] == 0)
}

@MainActor @Test func spectrumFindsATone() {
    let m = Master()
    m.update(boostDB: 0, balance: 0, sampleRate: 48000)
    var buf = (0..<8192).flatMap { i -> [Float] in let v = Float(0.5 * sin(2 * .pi * 1000 * Double(i) / 48000)); return [v, v] }
    m.process(&buf, frames: 8192, ch: 2)
    let s = Spectrum(master: m), levels = s.update()
    let peak = levels.indices.max { levels[$0] < levels[$1] }!
    #expect(abs(Spectrum.freq(Double(peak)) - 1000) < 80)
    #expect(abs(levels[peak] - (-6)) < 1.5) // 0.5 amplitude = -6 dBFS
}

@Test func importsAutoEQFile() {
    let text = """
    Preamp: -6.4 dB
    Filter 1: ON LSC Fc 105 Hz Gain 6.3 dB Q 0.70
    Filter 2: ON PK Fc 2150 Hz Gain -3.1 dB Q 1.85
    Filter 3: OFF PK Fc 5000 Hz Gain 2.0 dB Q 2.00
    Filter 4: ON HSC Fc 10000 Hz Gain -2.5 dB Q 0.70
    """
    let p = Profile.importParametric(text, name: "HD 600")!
    #expect(p.preamp == -6.4 && p.parametric && p.name == "HD 600")
    #expect(p.bands.map(\.type) == [.lowShelf, .peak, .highShelf])   // OFF filter skipped
    #expect(p.bands[1].freq == 2150 && p.bands[1].gain == -3.1 && p.bands[1].q == 1.85)
    #expect(Profile.importParametric("just some text", name: "x") == nil)
}

@Test func reverbLeavesATailAndStaysStable() {
    let rv = Reverb()
    rv.update(room: 1, damping: 0, mix: 0.5, sampleRate: 48000) // the most ringing setting
    var buf = [Float](repeating: 0, count: 2 * 48000 * 3)
    buf[0] = 1; buf[1] = 1 // one click
    rv.process(&buf, frames: 48000 * 3, ch: 2)
    let tail = buf[(2 * 9600)..<(2 * 14400)].map(abs).max()! // 200-300 ms after the click
    #expect(tail > 1e-4)                                      // the room is still sounding
    #expect(buf.allSatisfy { $0.isFinite && abs($0) < 2 })    // and never blows up

    let off = Reverb()
    off.update(room: 0.5, damping: 0.5, mix: 0, sampleRate: 48000)
    var dry: [Float] = [0.3, -0.3]
    off.process(&dry, frames: 1, ch: 2)
    #expect(dry == [0.3, -0.3])                               // off means untouched
}

@Test func listeningReminders() {
    var s = HearingSettings(); s.breakMinutes = 60; s.loudVolume = 0.75; s.loudMinutes = 15
    var t = ListeningTracker(), got: [Reminder] = []
    // 14.5 min loud, then 1 minute quiet volume: the loud run resets, no warning.
    for _ in 0..<29 { got += t.tick(30, listening: true, volume: 0.9, settings: s) }
    got += t.tick(60, listening: true, volume: 0.4, settings: s)
    #expect(got.isEmpty)
    // Another 15 min loud: one warning.
    for _ in 0..<30 { got += t.tick(30, listening: true, volume: 0.9, settings: s) }
    #expect(got == [.tooLoud(minutes: 15)])
    // A 5-minute pause counts as a break: the hour starts over.
    for _ in 0..<10 { got += t.tick(30, listening: false, volume: nil, settings: s) }
    #expect(t.session == 0)
    got = []
    for _ in 0..<120 { got += t.tick(30, listening: true, volume: nil, settings: s) } // unknown volume: no loud warnings
    #expect(got == [.takeBreak(minutes: 60)])
}

@Test func sittingAtTheLimitIsNotLoud() {
    var s = HearingSettings(); s.loudVolume = 0.5; s.loudMinutes = 5
    var t = ListeningTracker(), got: [Reminder] = []
    for _ in 0..<40 { got += t.tick(30, listening: true, volume: 0.5, settings: s) } // capped right at the limit
    #expect(got.isEmpty)
}

@Test func reverbPresetsDriveTheSlider() {
    var s = Settings()
    #expect(s.reverbChoice == "Off")
    s.chooseReverb("Hall")
    #expect(s.reverbChoice == "Hall" && s.reverbMix == 0.3)
    s.chooseReverb("Small Room")
    #expect(s.reverbChoice == "Small Room" && s.reverbMix == 0.12) // a different amount, not left behind
    s.reverbMix = 0.5                                              // fine-tuning keeps the room
    #expect(s.reverbChoice == "Small Room")
    s.chooseReverb("Off")
    #expect(s.reverbChoice == "Off" && s.reverbMix == 0)
}
