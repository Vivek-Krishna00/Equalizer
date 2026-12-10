import CoreAudio
import Foundation
import UserNotifications

// MARK: - Settings

struct HearingSettings: Codable, Equatable {
    var enabled = true
    var breakMinutes = 60.0  // remind to rest after this much listening without a break
    var loudVolume = 0.75    // output volume (0...1, boost included) that counts as loud
    var loudMinutes = 15.0   // remind after this long at loud volume
    var headphones: [String: Bool] = [:] // device UID -> override of the automatic guess

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = HearingSettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        breakMinutes = try c.decodeIfPresent(Double.self, forKey: .breakMinutes) ?? d.breakMinutes
        loudVolume = try c.decodeIfPresent(Double.self, forKey: .loudVolume) ?? d.loudVolume
        loudMinutes = try c.decodeIfPresent(Double.self, forKey: .loudMinutes) ?? d.loudMinutes
        headphones = try c.decodeIfPresent([String: Bool].self, forKey: .headphones) ?? [:]
    }
}

extension OutputDevice {
    /// Best guess: Bluetooth and USB/Thunderbolt DACs are usually headphones; the Mac's jack shows up
    /// as "Headphones". Anything named like a speaker isn't. The user can override per device.
    var looksLikeHeadphones: Bool {
        let n = name.lowercased()
        if ["speaker", "homepod", "soundbar", "monitor", "tv"].contains(where: n.contains) { return false }
        if ["headphone", "airpods", "buds", "earphone", "iem"].contains(where: n.contains) { return true }
        return [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE,
                kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeThunderbolt].contains(transport)
    }

    /// The device's own volume 0...1, or nil when it has none (a DAC with a hardware knob).
    var volume: Double? {
        for element in [kAudioObjectPropertyElementMain, 1, 2] {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                                  mScope: kAudioDevicePropertyScopeOutput, mElement: element)
            var v: Float32 = 0, size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectHasProperty(id, &addr), AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &v) == noErr { return Double(v) }
        }
        return nil
    }
}

// MARK: - Counting (pure, so it can be tested)

enum Reminder: Equatable { case takeBreak(minutes: Int), tooLoud(minutes: Int) }

struct ListeningTracker {
    var session = 0.0, loudRun = 0.0, quiet = 0.0 // seconds
    static let breakTaken = 5.0 * 60              // this much silence resets the session

    /// Advance by `dt` seconds. `volume` nil = unknown (no loudness reminders).
    mutating func tick(_ dt: Double, listening: Bool, volume: Double?, settings s: HearingSettings) -> [Reminder] {
        guard listening else {
            quiet += dt
            if quiet >= Self.breakTaken { session = 0; loudRun = 0 }
            return []
        }
        quiet = 0; session += dt
        if let volume, volume >= s.loudVolume { loudRun += dt } else { loudRun = 0 }
        var out: [Reminder] = []
        if session >= s.breakMinutes * 60 { out.append(.takeBreak(minutes: Int(session / 60))); session = 0 }
        if loudRun >= s.loudMinutes * 60 { out.append(.tooLoud(minutes: Int(loudRun / 60))); loudRun = 0 }
        return out
    }
}

// MARK: - Monitor

/// Checks every 30 s whether audio is playing on headphones, keeps a daily total, and sends reminders.
@Observable @MainActor
final class HearingMonitor {
    private(set) var onHeadphones = false
    private(set) var listening = false
    private(set) var volume: Double?        // effective, boost included
    private(set) var today = 0.0            // seconds on headphones today
    private(set) var session = 0.0          // seconds since the last break

    @ObservationIgnored private let store: Store
    @ObservationIgnored private var tracker = ListeningTracker()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let defaults = UserDefaults.standard
    static let interval = 30.0

    init(store: Store) {
        self.store = store
        today = history[Self.day(Date())] ?? 0
        if store.settings.hearing.enabled, !CommandLine.arguments.contains("--snapshot") { requestPermission() }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        check(advance: false)
    }

    func isHeadphones(_ d: OutputDevice) -> Bool { store.settings.hearing.headphones[d.uid] ?? d.looksLikeHeadphones }

    /// Seconds per day ("yyyy-MM-dd"), last 30 days.
    var history: [String: Double] { defaults.dictionary(forKey: "listening") as? [String: Double] ?? [:] }

    func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func check(advance: Bool = true) {
        let s = store.settings
        let device = AudioEngine.defaultOutput()
        onHeadphones = device.map(isHeadphones) ?? false
        volume = device?.volume.map { min(1.5, $0 * pow(10, s.enabled ? s.boost / 20 : 0)) }
        listening = s.hearing.enabled && onHeadphones && !AudioEngine.playingApps().isEmpty
        guard advance else { return }

        if listening {
            let key = Self.day(Date())
            var h = history
            h[key, default: 0] += Self.interval
            h = h.filter { $0.key >= Self.day(Date().addingTimeInterval(-30 * 86400)) }
            defaults.set(h, forKey: "listening")
            today = h[key] ?? 0
        } else if today > 0, history[Self.day(Date())] == nil {
            today = 0 // a new day started
        }
        for r in tracker.tick(Self.interval, listening: listening, volume: volume, settings: s.hearing) { notify(r, device: device?.name ?? "headphones") }
        session = tracker.session
    }

    func test() { notify(.takeBreak(minutes: 60), device: AudioEngine.defaultOutput()?.name ?? "headphones") }

    private func notify(_ r: Reminder, device: String) {
        let content = UNMutableNotificationContent()
        switch r {
        case .takeBreak(let m):
            content.title = "Time to rest your ears"
            content.body = "You've been listening on \(device) for \(Self.duration(Double(m) * 60)). A 5–10 minute break lets your ears recover."
        case .tooLoud(let m):
            content.title = "Your volume has been high"
            content.body = "Loud for \(m) minutes on \(device). Turning it down a few steps protects your hearing; you'll adjust to it in a minute."
        }
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    static func day(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f.string(from: d)
    }

    static func duration(_ seconds: Double) -> String {
        let m = Int(seconds / 60)
        return m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
}

// MARK: - Views

import SwiftUI

/// One line in the popover while listening on headphones.
struct HearingLine: View {
    let hearing: HearingMonitor
    let settings: HearingSettings

    var body: some View {
        if settings.enabled, hearing.onHeadphones {
            let loud = (hearing.volume ?? 0) >= settings.loudVolume
            HStack(spacing: 6) {
                Image(systemName: loud ? "ear.trianglebadge.exclamationmark" : "headphones")
                    .foregroundStyle(loud ? Color.orange : .secondary)
                Text("\(HearingMonitor.duration(hearing.today)) on headphones today")
                if hearing.session >= 600 { Text("· \(HearingMonitor.duration(hearing.session)) without a break").foregroundStyle(.secondary) }
                Spacer()
                if let v = hearing.volume {
                    Text("Volume \(Int((v * 100).rounded()))%").monospacedDigit()
                        .foregroundStyle(loud ? Color.orange : .secondary)
                        .help(loud ? "Above your loud limit. Turning it down protects your hearing." : "")
                }
            }
            .font(.caption)
        }
    }
}

struct HearingView: View {
    @Bindable var store: Store
    let hearing: HearingMonitor

    var body: some View {
        let h = $store.settings.hearing
        Form {
            SwiftUI.Section {
                Toggle("Remind me to protect my hearing", isOn: h.enabled)
                    .onChange(of: store.settings.hearing.enabled) { _, on in if on { hearing.requestPermission() } }
                Picker("Suggest a break after", selection: h.breakMinutes) {
                    ForEach([30.0, 45, 60, 90, 120], id: \.self) { Text(HearingMonitor.duration($0 * 60)).tag($0) }
                }
                LabeledContent("Volume counts as loud above") {
                    HStack {
                        Slider(value: Binding(get: { store.settings.hearing.loudVolume },
                                              set: { store.settings.hearing.loudVolume = ($0 * 20).rounded() / 20 }), in: 0.5...1)
                            .frame(maxWidth: 200)
                        Text("\(Int(store.settings.hearing.loudVolume * 100))%").monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                }
                Picker("Warn after loud listening for", selection: h.loudMinutes) {
                    ForEach([5.0, 10, 15, 30, 60], id: \.self) { Text(HearingMonitor.duration($0 * 60)).tag($0) }
                }
                Button("Send a Test Reminder") { hearing.test() }
            } header: {
                Text("Reminders")
            } footer: {
                Text("Only counts time on headphones while something is playing. Pausing for 5 minutes counts as a break. Volume includes Boost. Devices with a hardware volume knob don't report their volume, so only break reminders work for them.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            SwiftUI.Section("Last 7 days") {
                week
            }

            SwiftUI.Section {
                ForEach(AudioEngine.outputDevices().filter { !$0.isVirtual }) { d in
                    Toggle(isOn: Binding(get: { hearing.isHeadphones(d) },
                                         set: { store.settings.hearing.headphones[d.uid] = $0 })) {
                        Label(d.name, systemImage: d.symbol)
                    }
                }
            } header: {
                Text("Counts as headphones")
            } footer: {
                Text("Guessed from the connection type. Turn off anything that's really a speaker.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            SwiftUI.Section("Why this matters") {
                Text("Hearing damage depends on how loud and for how long, and it adds up over years without hurting. A common rule of thumb is 60/60: no more than about 60% volume for 60 minutes at a time. The WHO suggests keeping weekly listening around 80 dB, roughly a busy street, for no more than 40 hours. Ringing ears or muffled hearing after listening means it was too loud.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Hearing")
    }

    private var week: some View {
        let days = (0..<7).reversed().map { Date().addingTimeInterval(-Double($0) * 86400) }
        let history = hearing.history
        let values = days.map { history[HearingMonitor.day($0)] ?? 0 }
        let top = max(values.max() ?? 0, 3600)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(Array(zip(days, values)), id: \.0) { day, v in
                    VStack(spacing: 4) {
                        Text(v > 0 ? HearingMonitor.duration(v) : "").font(.caption2).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                        RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.7))
                            .frame(height: max(2, 90 * v / top))
                        Text(day.formatted(.dateTime.weekday(.abbreviated))).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 130, alignment: .bottom)
            Text("Total \(HearingMonitor.duration(values.reduce(0, +))) this week").font(.callout).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
