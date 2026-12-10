import Foundation
import Observation

enum FilterType: String, Codable, CaseIterable, Identifiable {
    case peak, lowShelf, highShelf, lowCut, highCut
    var id: Self { self }
    var label: String {
        ["peak": "Peak", "lowShelf": "Low Shelf", "highShelf": "High Shelf", "lowCut": "Low Cut", "highCut": "High Cut"][rawValue]!
    }
    /// Cuts remove everything past their frequency; gain doesn't apply.
    var usesGain: Bool { self != .lowCut && self != .highCut }
}

struct Band: Codable, Hashable, Identifiable {
    var id = UUID()
    var type = FilterType.peak
    var freq: Double
    var gain = 0.0
    var q = 1.41
    var enabled = true

    /// Does this band change the sound at all?
    var isActive: Bool { enabled && (!type.usesGain || abs(gain) > 0.01) }

    init(type: FilterType = .peak, freq: Double, gain: Double = 0, q: Double = 1.41) {
        (self.type, self.freq, self.gain, self.q) = (type, freq, gain, q)
    }

    /// Tolerates bands saved before `enabled` existed.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        type = try c.decode(FilterType.self, forKey: .type)
        freq = try c.decode(Double.self, forKey: .freq)
        gain = try c.decode(Double.self, forKey: .gain)
        q = try c.decode(Double.self, forKey: .q)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

struct Profile: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var preamp = 0.0
    var parametric = false
    var bands: [Band]

    static let graphicFreqs: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let flatID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    static func graphic(_ name: String, _ gains: [Double], preamp: Double = 0, id: UUID = UUID()) -> Profile {
        Profile(id: id, name: name, preamp: preamp, bands: zip(graphicFreqs, gains).map { Band(freq: $0, gain: $1) })
    }

    var isFlat: Bool { abs(preamp) < 0.01 && !bands.contains(where: \.isActive) }

    /// What Reset restores: a built-in preset's original shape, otherwise flat.
    // ponytail: presets are matched by name, so a renamed Bass Boost resets to flat. Store a preset key if that bites.
    private var original: Profile { Profile.presets.first { $0.name == name } ?? Profile.presets[0] }
    var isOriginal: Bool {
        preamp == original.preamp && bands.map { [$0.freq, $0.gain, $0.q] } == original.bands.map { [$0.freq, $0.gain, $0.q] }
            && bands.map(\.type) == original.bands.map(\.type) && bands.allSatisfy(\.enabled)
    }
    mutating func reset() { (bands, preamp) = (original.bands, original.preamp) }

    static let presets: [Profile] = [
        graphic("Flat", Array(repeating: 0, count: 10), id: flatID),
        graphic("Bass Boost", [6, 5, 4, 2, 0, 0, 0, 0, 0, 0], preamp: -6),
        graphic("Treble Boost", [0, 0, 0, 0, 0, 1, 2, 4, 5, 6], preamp: -6),
        graphic("Vocal", [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1], preamp: -4),
        graphic("Loudness", [5, 4, 2, 0, -1, 0, 1, 3, 4, 4], preamp: -5),
    ]
}

struct Settings: Codable {
    var enabled = true
    var profiles = Profile.presets
    var deviceProfiles: [String: UUID] = [:] // output device UID -> profile
    var appProfiles: [String: UUID] = [:]    // bundle ID -> profile
    var appVolumes: [String: Double] = [:]   // bundle ID -> 0...1; absent = untouched
    var boost = 0.0                          // dB over everything, 0...12; a limiter keeps it from clipping
    var balance = 0.0                        // -1 left ... +1 right
    var reverbMix = 0.0                      // 0 = off ... 1
    var reverbRoom = 0.55, reverbDamp = 0.5  // 0...1
    var hearing = HearingSettings()

    init() {}

    /// The profile for `id`, falling back to Flat.
    func profile(_ id: UUID?) -> Profile {
        profiles.first { $0.id == id } ?? profiles.first { $0.id == Profile.flatID } ?? Profile.presets[0]
    }

    /// Tolerates fields added in later versions, so an older settings file never resets to defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        profiles = try c.decodeIfPresent([Profile].self, forKey: .profiles) ?? d.profiles
        deviceProfiles = try c.decodeIfPresent([String: UUID].self, forKey: .deviceProfiles) ?? [:]
        appProfiles = try c.decodeIfPresent([String: UUID].self, forKey: .appProfiles) ?? [:]
        appVolumes = try c.decodeIfPresent([String: Double].self, forKey: .appVolumes) ?? [:]
        boost = try c.decodeIfPresent(Double.self, forKey: .boost) ?? 0
        balance = try c.decodeIfPresent(Double.self, forKey: .balance) ?? 0
        reverbMix = try c.decodeIfPresent(Double.self, forKey: .reverbMix) ?? 0
        reverbRoom = try c.decodeIfPresent(Double.self, forKey: .reverbRoom) ?? d.reverbRoom
        reverbDamp = try c.decodeIfPresent(Double.self, forKey: .reverbDamp) ?? d.reverbDamp
        hearing = try c.decodeIfPresent(HearingSettings.self, forKey: .hearing) ?? d.hearing
    }
}

@Observable @MainActor
final class Store {
    var settings: Settings {
        didSet { onChange?(); scheduleSave() }
    }
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var persist = true
    @ObservationIgnored private var saveItem: DispatchWorkItem?

    private static let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Equalizer", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("settings.json")
    }()

    init() {
        settings = (try? JSONDecoder().decode(Settings.self, from: Data(contentsOf: Self.url))) ?? Settings()
    }

    func profile(_ id: UUID?) -> Profile { settings.profile(id) }

    /// Debounced so slider drags don't hit the disk 60 times a second.
    private func scheduleSave() {
        guard persist else { return }
        saveItem?.cancel()
        let data = try? JSONEncoder().encode(settings)
        let item = DispatchWorkItem { try? data?.write(to: Self.url, options: .atomic) }
        saveItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
    }
}
