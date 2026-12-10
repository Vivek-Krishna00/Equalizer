import AppKit
import SwiftUI

// MARK: - Profile identity

extension Profile {
    var isLocked: Bool { id == Profile.flatID }
}

extension Store {
    /// Each profile's colour, like a record label: assigned by list position so neighbours never clash.
    // ponytail: colour can shift when a profile above is deleted. Store a colour per profile if that ever bothers anyone.
    func tint(_ id: UUID) -> Color {
        guard id != Profile.flatID, let i = settings.profiles.firstIndex(where: { $0.id == id }) else { return .gray }
        let palette: [Color] = [.blue, .orange, .pink, .purple, .green, .teal, .indigo, .red, .mint, .yellow]
        return palette[(i - 1 + palette.count) % palette.count]
    }
}

extension Store {
    /// Device and app names that currently use `id`.
    func usage(of id: UUID) -> [String] {
        let devices = AudioEngine.outputDevices().filter { profile(settings.deviceProfiles[$0.uid]).id == id }.map(\.name)
        let apps = settings.appProfiles.filter { $0.value == id }.keys.sorted().map(AppInfo.name)
        return devices + apps
    }
}

enum AppInfo {
    static func url(_ bundle: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) }
    static func name(_ bundle: String) -> String {
        url(bundle).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundle
    }
    static func icon(_ bundle: String) -> NSImage {
        url(bundle).map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .applicationBundle)
    }
}

// MARK: - EQ surface: bands and the resulting curve on one frequency axis

struct EQSurface: View {
    @Binding var profile: Profile
    var editable: Bool
    var compact: Bool
    @Binding var selected: UUID?
    var tint: Color
    /// Shows a live spectrum of what's playing behind the curve.
    var engine: AudioEngine? = nil
    @Local private var grabbed: UUID? // band held by the current drag; nil between drags

    private static let minF = 20.0, maxF = 20000.0, range = 15.0, fs = 48000.0
    private var labelBand: CGFloat { compact ? 14 : 18 }

    var body: some View {
        GeometryReader { geo in
            let plot = CGSize(width: geo.size.width, height: geo.size.height - labelBand)
            Group {
                if let engine {
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !engine.running)) { _ in
                        Canvas { ctx, _ in draw(&ctx, plot, spectrum: engine.running ? engine.spectrum.update() : nil) }
                    }
                    .onAppear { engine.watchers += 1 }
                    .onDisappear { engine.watchers -= 1 }
                } else {
                    Canvas { ctx, _ in draw(&ctx, plot, spectrum: nil) }
                }
            }
                .contentShape(Rectangle())
                .gesture(editable ? drag(plot) : nil)
                .simultaneousGesture(editable ? clickTap(plot) : nil)
                .simultaneousGesture(editable ? resetTap(plot) : nil)
                .onContinuousHover { phase in
                    guard editable else { return }
                    if case .active = phase { (profile.parametric ? NSCursor.openHand : NSCursor.resizeUpDown).set() }
                    else { NSCursor.arrow.set() }
                }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Equalizer")
        .accessibilityChildren {
            ForEach($profile.bands) { $band in
                Rectangle()
                    .accessibilityLabel(Self.hz(band.freq) + " hertz")
                    .accessibilityValue(String(format: "%+.1f decibels", band.gain))
                    .accessibilityAdjustableAction { dir in
                        guard editable else { return }
                        let limit = profile.parametric ? Self.range : 12
                        band.gain = min(max(band.gain + (dir == .increment ? 1 : -1), -limit), limit)
                    }
            }
        }
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, spectrum: [Float]?) {
        let frame = CGRect(origin: .zero, size: size)
        ctx.fill(Path(roundedRect: frame, cornerRadius: 8), with: .color(.primary.opacity(0.035)))
        ctx.stroke(Path(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 8), with: .color(.primary.opacity(0.08)), lineWidth: 1)

        // What's playing right now, 0 dBFS at the top to -90 at the bottom. Its own scale, behind everything.
        if let spectrum {
            var area = Path()
            area.move(to: CGPoint(x: 0, y: size.height))
            for (i, db) in spectrum.enumerated() {
                let x = Self.x(Spectrum.freq(Double(i)), size.width)
                area.addLine(to: CGPoint(x: x, y: size.height * CGFloat(db / Spectrum.floor)))
            }
            area.addLine(to: CGPoint(x: size.width, y: size.height)); area.closeSubpath()
            ctx.fill(area, with: .linearGradient(Gradient(colors: [.primary.opacity(0.16), .primary.opacity(0.04)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        }

        // Named frequency ranges, so a position on the axis means something.
        if !compact {
            for r in Region.all {
                let x0 = Self.x(r.range.lowerBound, size.width), x1 = Self.x(r.range.upperBound, size.width)
                if r.range.lowerBound > Self.minF {
                    ctx.stroke(line(CGPoint(x: x0, y: 0), CGPoint(x: x0, y: 22)), with: .color(.primary.opacity(0.1)), lineWidth: 1)
                }
                let label = ctx.resolve(Text(r.name).font(.system(size: 10, weight: .medium)).foregroundStyle(.tertiary))
                if label.measure(in: size).width + 8 < x1 - x0 { ctx.draw(label, at: CGPoint(x: (x0 + x1) / 2, y: 12)) }
            }
        }

        // Grid: 0 dB strong, ±6/±12 faint, decades faint.
        for db in [-12.0, -6, 0, 6, 12] {
            let y = Self.y(db, size.height)
            ctx.stroke(line(CGPoint(x: 0, y: y), CGPoint(x: size.width, y: y)),
                       with: .color(.primary.opacity(db == 0 ? 0.16 : 0.06)), lineWidth: 1)
            if !compact, db != 0 {
                ctx.draw(Text(String(format: "%+.0f", db)).font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary),
                         at: CGPoint(x: 6, y: y - 1), anchor: .bottomLeading)
            }
        }
        for f in [100.0, 1000, 10000] {
            let x = Self.x(f, size.width)
            ctx.stroke(line(CGPoint(x: x, y: 0), CGPoint(x: x, y: size.height)), with: .color(.primary.opacity(0.05)), lineWidth: 1)
        }

        // Combined response (what you hear). Fill to 0 dB, then stroke.
        let coeffs = profile.bands.map { Coeffs($0, sampleRate: Self.fs) }
        let zero = Self.y(0, size.height)
        var curve = Path(), area = Path()
        for px in stride(from: 0, through: size.width, by: 2) {
            let f = Self.freq(px, size.width)
            let db = coeffs.reduce(0) { $0 + $1.magnitudeDB(at: f, sampleRate: Self.fs) }
            let p = CGPoint(x: px, y: Self.y(min(max(db, -Self.range), Self.range), size.height))
            if px == 0 { curve.move(to: p); area.move(to: CGPoint(x: 0, y: zero)) }
            curve.addLine(to: p); area.addLine(to: p)
        }
        area.addLine(to: CGPoint(x: size.width, y: zero)); area.closeSubpath()
        ctx.fill(area, with: .color(tint.opacity(0.14)))
        ctx.stroke(curve, with: .color(tint), style: StrokeStyle(lineWidth: compact ? 1.75 : 2, lineCap: .round, lineJoin: .round))

        // The selected band on its own, so you can see exactly what that one knob does.
        if !compact, let b = profile.bands.first(where: { $0.id == selected }), b.isActive {
            let c = Coeffs(b, sampleRate: Self.fs)
            var own = Path()
            own.move(to: CGPoint(x: 0, y: zero))
            for px in stride(from: 0, through: size.width, by: 2) {
                let db = c.magnitudeDB(at: Self.freq(px, size.width), sampleRate: Self.fs)
                own.addLine(to: CGPoint(x: px, y: Self.y(min(max(db, -Self.range), Self.range), size.height)))
            }
            own.addLine(to: CGPoint(x: size.width, y: zero)); own.closeSubpath()
            ctx.fill(own, with: .color(tint.opacity(0.22)))
        }

        // Bands (what you set): a bar from 0 dB to the exact gain, knob at the end. Switched-off bands are dashed.
        let r: CGFloat = compact ? 4.5 : 6
        for b in profile.bands.filter({ $0.id != selected }) + profile.bands.filter({ $0.id == selected }) {
            let x = Self.x(b.freq, size.width), y = Self.y(b.type.usesGain ? b.gain : 0, size.height)
            let active = b.id == selected, on = b.enabled
            ctx.stroke(line(CGPoint(x: x, y: zero), CGPoint(x: x, y: y)),
                       with: .color(tint.opacity(on ? (active ? 0.7 : 0.35) : 0.15)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            let knob = Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            ctx.fill(knob, with: .color(Color(nsColor: .controlBackgroundColor)))
            ctx.stroke(knob, with: .color(on ? tint : .secondary),
                       style: StrokeStyle(lineWidth: active ? 2.5 : 1.75, dash: on ? [] : [2, 2]))
        }

        // Readout for the band being adjusted: exact frequency and gain, since the stems are the faders.
        if let b = profile.bands.first(where: { $0.id == selected }) {
            let x = Self.x(b.freq, size.width), y = Self.y(b.gain, size.height)
            let above = b.gain >= 0 ? y - r - 10 : y + r + 10
            ctx.draw(Text(Self.hz(b.freq) + " Hz  " + (b.type.usesGain ? String(format: "%+.1f dB", b.gain) : b.type.label))
                        .font(.system(size: compact ? 10 : 11, weight: .medium).monospacedDigit()).foregroundStyle(tint),
                     at: CGPoint(x: min(max(x, 52), size.width - 52), y: min(max(above, 8), size.height - 8)))
        }

        // Frequency labels under the plot: each band in graphic mode, decades in parametric.
        let freqs = profile.parametric ? [20.0, 100, 1000, 10000, 20000] : profile.bands.map(\.freq)
        for f in freqs {
            ctx.draw(Text(Self.hz(f)).font(.system(size: compact ? 9 : 10).monospacedDigit()).foregroundStyle(.secondary),
                     at: CGPoint(x: min(max(Self.x(f, size.width), 8), size.width - 8), y: size.height + labelBand / 2 + 1))
        }
    }

    private func line(_ a: CGPoint, _ b: CGPoint) -> Path { Path { $0.move(to: a); $0.addLine(to: b) } }

    private func nearest(_ p: CGPoint, _ size: CGSize) -> Int? {
        profile.bands.indices.min { a, b in
            dist(profile.bands[a], p, size) < dist(profile.bands[b], p, size)
        }
    }

    /// Bands whose knob is under the pointer, closest first.
    private func under(_ p: CGPoint, _ size: CGSize) -> [Band] {
        let hit: CGFloat = compact ? 9 : 11
        return profile.bands.filter { dist($0, p, size) <= hit }.sorted { dist($0, p, size) < dist($1, p, size) }
    }

    /// The band a press at `p` means: the selected one if it's under the pointer (so a stack can be
    /// cycled with clicks, then dragged), otherwise the closest knob, otherwise the nearest band.
    private func target(_ p: CGPoint, _ size: CGSize) -> UUID? {
        let hits = under(p, size)
        if let sel = selected, hits.contains(where: { $0.id == sel }) { return sel }
        return hits.first?.id ?? nearest(p, size).map { profile.bands[$0].id }
    }

    private func dist(_ b: Band, _ p: CGPoint, _ size: CGSize) -> CGFloat {
        let dx = Self.x(b.freq, size.width) - p.x
        return profile.parametric ? hypot(dx, Self.y(b.type.usesGain ? b.gain : 0, size.height) - p.y) : abs(dx)
    }

    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { g in
                if grabbed == nil { grabbed = target(g.startLocation, size); selected = grabbed }
                guard let i = profile.bands.firstIndex(where: { $0.id == grabbed }) else { return }
                let limit = profile.parametric ? Self.range : 12
                let old = profile.bands[i].gain
                let new = (min(max(Self.db(g.location.y, size.height), -limit), limit) * 2).rounded() / 2
                if profile.bands[i].type.usesGain { profile.bands[i].gain = new } // cuts only move sideways
                if profile.bands[i].type.usesGain, (new == 0 && old != 0) || (old < 0 && new > 0) || (old > 0 && new < 0) {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                if profile.parametric {
                    profile.bands[i].freq = min(max(Self.freq(g.location.x, size.width), Self.minF), Self.maxF).rounded()
                }
            }
            .onEnded { _ in grabbed = nil }
    }

    /// Click selects; clicking a stack of overlapping knobs again moves to the next one underneath.
    private func clickTap(_ size: CGSize) -> some Gesture {
        SpatialTapGesture().onEnded { v in
            let hits = under(v.location, size)
            if hits.count > 1, let i = hits.firstIndex(where: { $0.id == selected }) {
                selected = hits[(i + 1) % hits.count].id
            } else {
                selected = target(v.location, size)
            }
        }
    }

    private func resetTap(_ size: CGSize) -> some Gesture {
        SpatialTapGesture(count: 2).onEnded { v in
            if let id = target(v.location, size), let i = profile.bands.firstIndex(where: { $0.id == id }) { profile.bands[i].gain = 0 }
        }
    }

    static func hz(_ f: Double) -> String {
        f >= 1000 ? (f.truncatingRemainder(dividingBy: 1000) == 0 ? "\(Int(f / 1000))k" : String(format: "%.1fk", f / 1000)) : "\(Int(f))"
    }
    static func x(_ f: Double, _ w: CGFloat) -> CGFloat { w * log(f / minF) / log(maxF / minF) }
    static func freq(_ x: CGFloat, _ w: CGFloat) -> Double { minF * pow(maxF / minF, x / w) }
    static func y(_ db: Double, _ h: CGFloat) -> CGFloat { h / 2 - CGFloat(db / range) * (h / 2 - 8) }
    static func db(_ y: CGFloat, _ h: CGFloat) -> Double { Double((h / 2 - y) / (h / 2 - 8)) * range }
}

// MARK: - Menu bar popover

struct MenuView: View {
    @Bindable var store: Store
    let engine: AudioEngine
    @Environment(\.openWindow) private var openWindow
    @Local private var launchAtLogin = LaunchAtLogin.isOn
    @Local private var expanded: String?
    @Local private var playing: [String] = []
    @Local private var devices: [OutputDevice] = []
    var previewApps: [String]? = nil // snapshot only
    @Environment(HearingMonitor.self) private var hearing: HearingMonitor?

    private var on: Bool { store.settings.enabled }

    /// Apps worth listing: playing audio now, plus running apps that already have their own profile.
    private var apps: [String] {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let assigned = store.settings.appProfiles.keys.filter { running.contains($0) && !playing.contains($0) }.sorted()
        return playing + assigned
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.bottom, 14)
            master.padding(.bottom, 14).opacity(on ? 1 : 0.5).disabled(!on)
            if let hearing, hearing.onHeadphones, store.settings.hearing.enabled {
                HearingLine(hearing: hearing, settings: store.settings.hearing).padding(.bottom, 14)
                    .onTapGesture { openEditor(.hearing) }
            }

            if let error = engine.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
            }

            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("Output")
                ForEach(devices) { d in
                    let current = d.uid == engine.device?.uid
                    SourceRow(store: store, expandedKey: $expanded, key: "device:" + d.uid,
                              selection: $store.settings.deviceProfiles[d.uid], noneLabel: nil, dimmed: !current) {
                        Image(systemName: d.symbol).foregroundStyle(current ? .primary : .secondary)
                    } title: {
                        Text(d.name)
                    }
                }

                Divider().padding(.vertical, 6)

                sectionLabel("Apps playing audio")
                if apps.isEmpty {
                    Text("Nothing is playing. Start audio in any app and it shows up here with its own profile option.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(apps, id: \.self) { bundle in
                    SourceRow(store: store, expandedKey: $expanded, key: "app:" + bundle,
                              selection: $store.settings.appProfiles[bundle], noneLabel: "Device Profile", dimmed: false,
                              fallback: engine.device.map { store.settings.deviceProfiles[$0.uid] } ?? nil,
                              volume: $store.settings.appVolumes[bundle]) {
                        Image(nsImage: AppInfo.icon(bundle)).resizable().frame(width: 18, height: 18)
                    } title: {
                        Text(AppInfo.name(bundle))
                    }
                }
            }
            .opacity(on ? 1 : 0.5)
            .disabled(!on)

            HStack(spacing: 8) {
                if on {
                    CompareButton(engine: engine)
                } else {
                    Text("Off. Audio plays unchanged.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Learn", systemImage: "graduationcap") { openEditor(.learn) }
                    .buttonStyle(.borderless).help("What every control does, with tones to listen to")
                Menu {
                    Toggle("Launch at Login", isOn: $launchAtLogin)
                    Divider()
                    Button("Quit Equalizer") { NSApp.terminate(nil) }.keyboardShortcut("q")
                } label: {
                    Image(systemName: "gearshape")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Settings")
                .onChange(of: launchAtLogin) { LaunchAtLogin.isOn = $1 }
            }
            .padding(.top, 14)
        }
        .padding(16)
        .frame(width: 400)
        .environment(engine)
        .onAppear {
            refresh()
            if expanded == nil, let uid = engine.device?.uid { expanded = "device:" + uid }
        }
        .task {
            // Refresh only while the popover is open; the task is cancelled when it closes.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                refresh()
            }
        }
    }

    private func openEditor(_ section: Section?) {
        if let section { Nav.shared.section = section }
        openWindow(id: "editor")
        NSApp.activate()
    }

    /// Applies to everything after the profiles: louder than 100% for quiet videos, and left/right.
    private var master: some View {
        let boost = Binding(get: { store.settings.boost }, set: { store.settings.boost = ($0 * 2).rounded() / 2 })
        let balance = Binding(get: { store.settings.balance }, set: { store.settings.balance = abs($0) < 0.05 ? 0 : $0 }) // snaps to centre
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("Boost").foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                Slider(value: boost, in: 0...12).labelsHidden().controlSize(.mini)
                    .help("Make everything louder than the system maximum, up to +12 dB")
                Text(store.settings.boost == 0 ? "Off" : String(format: "+%.1f dB", store.settings.boost))
                    .monospacedDigit().frame(width: 58, alignment: .trailing)
            }
            if store.settings.boost > 0 { LimiterLight(engine: engine).padding(.leading, 62) }
            HStack(spacing: 10) {
                Text("Balance").foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                Text("L").foregroundStyle(.tertiary)
                Slider(value: balance, in: -1...1).labelsHidden().controlSize(.mini)
                    .help("Move sound left or right. Snaps to centre.")
                Text("R").foregroundStyle(.tertiary)
                Text(store.settings.balance == 0 ? "Centre"
                     : String(format: "%@ %.0f%%", store.settings.balance < 0 ? "L" : "R", abs(store.settings.balance) * 100))
                    .monospacedDigit().frame(width: 58, alignment: .trailing)
            }
            HStack(spacing: 10) {
                Text("Reverb").foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                Picker("Room", selection: Binding(get: { store.settings.reverbChoice },
                                                  set: { store.settings.chooseReverb($0) })) {
                    Text("Off").tag("Off")
                    Divider()
                    ForEach(Room.all) { Text($0.name).tag($0.name) }
                    if store.settings.reverbChoice == "Custom" { Text("Custom").tag("Custom") }
                }
                .labelsHidden().controlSize(.mini).fixedSize()
                .help(store.settings.reverbMix == 0 ? "Pick a room to add its echoes"
                      : Room.matching(store.settings)?.about ?? "")
                Slider(value: Binding(get: { store.settings.reverbMix },
                                      set: { store.settings.reverbMix = $0 < 0.01 ? 0 : $0 }), in: 0...Room.maxMix)
                    .labelsHidden().controlSize(.mini)
                    .help("How much of the room you hear. All the way left is off.")
                Text(store.settings.reverbMix == 0 ? "Off" : String(format: "%.0f%%", store.settings.reverbMix / Room.maxMix * 100))
                    .monospacedDigit().frame(width: 58, alignment: .trailing)
            }
        }
        .font(.caption)
    }

    /// Queries Core Audio off the main thread: it can stall when the audio system is busy.
    private func refresh() {
        let current = engine.device?.uid, preview = previewApps
        Task.detached {
            let all = AudioEngine.outputDevices().filter { !$0.isVirtual || $0.uid == current }
            let found = all.filter { $0.uid == current } + all.filter { $0.uid != current } // current device first
            let apps = preview ?? AudioEngine.playingApps()
            await MainActor.run { devices = found; playing = apps }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Equalizer").font(.headline)
            Spacer()
            Button("Edit Profiles…") { openEditor(nil) }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            Toggle("Equalizer", isOn: $store.settings.enabled)
                .toggleStyle(.switch).labelsHidden().tint(.green)
                .help(on ? "Turn off the equalizer" : "Turn on the equalizer")
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(.secondary)
    }
}

/// One output device or app: icon, name, profile menu, and a button that opens its EQ inline.
struct SourceRow<Icon: View, Title: View>: View {
    @Bindable var store: Store
    @Binding var expandedKey: String?
    let key: String
    @Binding var selection: UUID?
    let noneLabel: String?
    let dimmed: Bool
    var fallback: UUID? = nil
    /// Per-app volume; nil binding hides the control, nil value means 100% (untouched).
    var volume: Binding<Double?>? = nil
    @ViewBuilder let icon: Icon
    @ViewBuilder let title: Title

    private var isOpen: Bool { expandedKey == key }
    /// The profile this row actually plays through (an app on "Device Profile" uses the device's).
    private var effective: UUID { store.profile(selection ?? (noneLabel == nil ? nil : fallback)).id }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                icon.frame(width: 20)
                title.lineLimit(1).foregroundStyle(dimmed ? .secondary : .primary)
                Spacer(minLength: 8)
                ProfilePicker(store: store, selection: $selection, noneLabel: noneLabel)
                    .controlSize(.small)
                Button {
                    withAnimation(.snappy(duration: 0.2)) { expandedKey = isOpen ? nil : key }
                } label: {
                    Image(systemName: isOpen ? "xmark" : "slider.horizontal.3")
                        .frame(width: 22, height: 22)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(isOpen ? "Close equalizer" : "Show equalizer")
            }
            .padding(.horizontal, 12)
            .frame(height: 40)

            if let volume { VolumeLine(volume: volume).padding(.leading, 42).padding(.trailing, 12).padding(.bottom, 8) }

            if isOpen {
                InlineEQ(store: store, profileID: effective)
                    .padding([.horizontal, .bottom], 8)
                    .transition(.opacity)
            }
        }
        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.06)))
    }
}

/// Mute button, slider and percentage for one app. Clicking the percentage resets to 100%.
struct VolumeLine: View {
    @Binding var volume: Double?

    private var v: Double { volume ?? 1 }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                volume = v > 0 ? 0 : nil
            } label: {
                Image(systemName: v == 0 ? "speaker.slash.fill" : v < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill")
                    .frame(width: 18)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(v == 0 ? .red : .secondary)
            .help(v == 0 ? "Unmute" : "Mute")

            Slider(value: Binding(get: { v }, set: { volume = $0 }), in: 0...1)
                .controlSize(.small)
                .accessibilityLabel("Volume")
                .accessibilityValue("\(Int((v * 100).rounded())) percent")

            Button { volume = nil } label: {
                Text("\(Int((v * 100).rounded()))%")
                    .monospacedDigit()
                    .frame(width: 38, alignment: .trailing)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(volume == nil ? .secondary : .primary)
            .help("Reset to 100%")
            .disabled(volume == nil)
        }
        .font(.caption)
    }
}

/// The profile's EQ, editable in place: LED faders in graphic mode, the curve in parametric mode.
struct InlineEQ: View {
    @Bindable var store: Store
    let profileID: UUID
    @Environment(AudioEngine.self) private var engine: AudioEngine?
    @Local private var selected: UUID?

    var body: some View {
        if let i = store.settings.profiles.firstIndex(where: { $0.id == profileID }) {
            let p = store.settings.profiles[i]
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(p.name).font(.callout.weight(.medium))
                    Text("· \(p.bands.count) band").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button { store.settings.profiles[i].reset() } label: { Image(systemName: "arrow.counterclockwise") }
                        .buttonStyle(.borderless).controlSize(.small)
                        .disabled(p.isLocked || p.isOriginal)
                        .help("Reset \(p.name)")
                        .accessibilityLabel("Reset \(p.name)")
                    Picker("Mode", selection: $store.settings.profiles[i].parametric) {
                        Text("Graphic").tag(false)
                        Text("Parametric").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
                }
                if p.isLocked {
                    Text("Flat passes audio through untouched. Choose another profile to shape it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Group {
                    if p.parametric {
                        EQSurface(profile: $store.settings.profiles[i], editable: !p.isLocked, compact: true,
                                  selected: $selected, tint: store.tint(p.id), engine: engine)
                            .frame(height: 150)
                    } else {
                        LEDFaders(profile: $store.settings.profiles[i], editable: !p.isLocked)
                    }
                }
                HStack(spacing: 10) {
                    Text("Preamp").foregroundStyle(.secondary)
                    Slider(value: $store.settings.profiles[i].preamp, in: -20...10).controlSize(.mini)
                    Text(String(format: "%+.1f dB", p.preamp)).monospacedDigit().frame(width: 58, alignment: .trailing)
                }
                .font(.caption)
                .disabled(p.isLocked)
            }
            .padding(12)
            .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 8))
        }
    }
}

/// Graphic EQ as a row of LED meters: segments light from 0 dB to the band's gain.
struct LEDFaders: View {
    @Binding var profile: Profile
    let editable: Bool

    var body: some View {
        HStack(spacing: 0) {
            ForEach($profile.bands) { $band in
                VStack(spacing: 6) {
                    Text(band.gain == 0 ? "0" : String(format: "%+.0f", band.gain))
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(band.gain == 0 ? .secondary : .primary)
                    LEDFader(gain: $band.gain, editable: editable)
                        .frame(width: 24, height: 150)
                        .accessibilityLabel(EQSurface.hz(band.freq) + " hertz")
                    VStack(spacing: 0) {
                        Text(EQSurface.hz(band.freq))
                        Text("Hz")
                    }
                    .font(.system(size: 9).monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .opacity(editable ? 1 : 0.6)
    }
}

struct LEDFader: View {
    @Binding var gain: Double
    let editable: Bool

    private static let range = 12.0, steps = 24 // one segment per dB, centre = 0 dB
    private static let pad: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            Canvas { ctx, size in
                let cx = size.width / 2
                for i in 0...Self.steps {
                    let db = Self.range - Double(i) * (2 * Self.range / Double(Self.steps))
                    let y = Self.y(db, h)
                    if i == Self.steps / 2 {
                        ctx.fill(Path(CGRect(x: cx - 9, y: y - 0.75, width: 18, height: 1.5)), with: .color(.primary.opacity(0.35)))
                        continue
                    }
                    let lit = (gain > 0 && db > 0 && db <= gain + 0.01) || (gain < 0 && db < 0 && db >= gain - 0.01)
                    let color: Color = !lit ? .primary.opacity(0.13) : (abs(db) > 6 ? .orange : .green)
                    ctx.fill(Path(roundedRect: CGRect(x: cx - 3.5, y: y - 1, width: 7, height: 2), cornerRadius: 1),
                             with: .color(color))
                }
                let ky = Self.y(gain, h)
                let knob = Path(ellipseIn: CGRect(x: cx - 5, y: ky - 5, width: 10, height: 10))
                ctx.drawLayer { layer in
                    layer.addFilter(.shadow(color: .black.opacity(0.35), radius: 1.5, y: 1))
                    layer.fill(knob, with: .color(.white))
                }
                ctx.stroke(knob, with: .color(.black.opacity(0.45)), lineWidth: 1.5)
            }
            .contentShape(Rectangle())
            .gesture(editable ? DragGesture(minimumDistance: 1).onChanged { g in
                let new = (min(max(Self.db(g.location.y, h), -Self.range), Self.range) * 2).rounded() / 2
                if (new == 0 && gain != 0) || (gain < 0 && new > 0) || (gain > 0 && new < 0) {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                gain = new
            } : nil)
            .onTapGesture(count: 2) { if editable { gain = 0 } }
            .onContinuousHover { phase in
                if editable, case .active = phase { NSCursor.resizeUpDown.set() } else { NSCursor.arrow.set() }
            }
        }
        .accessibilityValue(String(format: "%+.1f decibels", gain))
        .accessibilityAdjustableAction { dir in
            guard editable else { return }
            gain = min(max(gain + (dir == .increment ? 1 : -1), -Self.range), Self.range)
        }
        .help(editable ? "Drag to adjust. Double-click to reset." : "")
    }

    static func y(_ db: Double, _ h: CGFloat) -> CGFloat { pad + CGFloat((range - db) / (2 * range)) * (h - 2 * pad) }
    static func db(_ y: CGFloat, _ h: CGFloat) -> Double { range - Double((y - pad) / (h - 2 * pad)) * 2 * range }
}

// MARK: - Editor window

enum Section: Hashable {
    case profile(UUID), devices, apps, learn, hearing
}

/// Which editor page is showing; shared so the popover can open a specific one.
@Observable @MainActor
final class Nav {
    static let shared = Nav()
    var section: Section? = .devices
}

struct EditorView: View {
    @Bindable var store: Store
    let engine: AudioEngine
    @Environment(HearingMonitor.self) private var hearing: HearingMonitor?
    @Bindable private var nav = Nav.shared
    private var selection: Section? {
        get { nav.section }
        nonmutating set { nav.section = newValue }
    }

    init(store: Store, engine: AudioEngine, initial: Section? = nil) {
        self.store = store; self.engine = engine
        if let initial { Nav.shared.section = initial }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $nav.section) {
                SwiftUI.Section {
                    Label("Learn", systemImage: "graduationcap").tag(Section.learn)
                    Label("Hearing", systemImage: "ear").tag(Section.hearing)
                }
                SwiftUI.Section("Profiles") {
                    ForEach(store.settings.profiles) { p in
                        Label { Text(p.name) } icon: { Circle().fill(store.tint(p.id)).frame(width: 8, height: 8) }
                        .tag(Section.profile(p.id))
                        .contextMenu {
                            Button("Duplicate") { duplicate(p) }
                            Button("Delete", role: .destructive) { delete(p.id) }.disabled(p.isLocked)
                        }
                    }
                }
                SwiftUI.Section("Routing") {
                    Label("Output Devices", systemImage: "hifispeaker").tag(Section.devices)
                    Label("Apps", systemImage: "square.grid.2x2").tag(Section.apps)
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider()
                    HStack(spacing: 2) {
                        Button { add() } label: { Image(systemName: "plus").frame(width: 22, height: 20) }
                            .help("New Profile")
                        Button { if case .profile(let id) = selection { delete(id) } } label: {
                            Image(systemName: "minus").frame(width: 22, height: 20)
                        }
                        .help("Delete Profile")
                        .disabled(!canDelete)
                        Button { if let id = importCorrection(into: store) { selection = .profile(id) } } label: {
                            Image(systemName: "square.and.arrow.down").frame(width: 22, height: 20)
                        }
                        .help("Import Headphone Correction (AutoEQ)…")
                        Spacer()
                    }
                    .buttonStyle(.borderless)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                }
            }
        } detail: {
            switch selection {
            case .profile(let id):
                if let i = store.settings.profiles.firstIndex(where: { $0.id == id }) {
                    ProfileEditor(store: store, engine: engine, index: i, duplicate: { duplicate(store.settings.profiles[i]) },
                                  delete: { delete(id) })
                        .id(id)
                }
            case .apps: AppsView(store: store)
            case .learn: LearnView(store: store, engine: engine) { selection = .profile($0) }
            case .hearing: if let hearing { HearingView(store: store, hearing: hearing) }
            default: DevicesView(store: store, engine: engine)
            }
        }
        .frame(minWidth: 760, minHeight: 520)
    }

    private var canDelete: Bool {
        if case .profile(let id) = selection { return id != Profile.flatID }
        return false
    }

    private func add() {
        let p = Profile.graphic("New Profile", Array(repeating: 0, count: 10))
        store.settings.profiles.append(p)
        selection = .profile(p.id)
    }

    private func duplicate(_ p: Profile) {
        var copy = p
        copy.id = UUID(); copy.name = p.name + " Copy"
        copy.bands = p.bands.map { var b = $0; b.id = UUID(); return b }
        store.settings.profiles.append(copy)
        selection = .profile(copy.id)
    }

    private func delete(_ id: UUID) {
        guard id != Profile.flatID else { return }
        if selection == .profile(id) { selection = .profile(Profile.flatID) }
        store.settings.deviceProfiles = store.settings.deviceProfiles.filter { $0.value != id }
        store.settings.appProfiles = store.settings.appProfiles.filter { $0.value != id }
        store.settings.profiles.removeAll { $0.id == id }
    }
}

struct ProfileEditor: View {
    @Bindable var store: Store
    let engine: AudioEngine
    let index: Int
    let duplicate: () -> Void
    let delete: () -> Void
    @Local private var selected: UUID?

    private var profile: Binding<Profile> { $store.settings.profiles[index] }
    private var p: Profile { profile.wrappedValue }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if p.isLocked {
                    Label("Flat is the reference: audio passes through untouched. Duplicate it to start a new profile.",
                          systemImage: "lock")
                        .font(.callout).foregroundStyle(.secondary)
                }

                EQSurface(profile: profile, editable: !p.isLocked, compact: false, selected: $selected, tint: store.tint(p.id),
                          engine: engine)
                    .frame(height: 300)

                if let b = p.bands.firstIndex(where: { $0.id == selected }) {
                    BandExplainer(band: profile.bands[b], index: b, tint: store.tint(p.id), editable: !p.isLocked)
                } else {
                    Text(p.parametric
                         ? "Click a band to see what it does. Drag it to move it; double-click to reset its gain. The grey shape behind is what's playing right now."
                         : "Click or drag a band to see what that range does. Double-click to reset it to 0 dB. The grey shape behind is what's playing right now.")
                        .font(.callout).foregroundStyle(.secondary)
                }

                if p.parametric {
                    BandGrid(profile: profile, selected: $selected, tint: store.tint(p.id)).disabled(p.isLocked)
                }

                LabeledContent("Preamp") {
                    HStack(spacing: 10) {
                        Slider(value: profile.preamp, in: -20...10).frame(maxWidth: 260)
                        Text(String(format: "%+.1f dB", p.preamp)).monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 64, alignment: .trailing)
                    }
                }
                .disabled(p.isLocked)
                .help("Lower the preamp when boosting so loud passages don't clip.")

                Divider()
                let users = store.usage(of: p.id)
                Text(users.isEmpty ? "Not used by any device or app yet." : "Used by " + ListFormatter.localizedString(byJoining: users) + ".")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(24)
        }
        .navigationTitle(p.isLocked ? .constant(p.name) : profile.name)
        .toolbar {
            ToolbarItem(placement: .navigation) { CompareButton(engine: engine) }
            ToolbarItem(placement: .principal) {
                Picker("Mode", selection: profile.parametric) {
                    Text("Graphic").tag(false)
                    Text("Parametric").tag(true)
                }
                .pickerStyle(.segmented).fixedSize()
                .disabled(p.isLocked)
            }
            ToolbarItem {
                Button { profile.wrappedValue.reset() } label: { Label("Reset", systemImage: "arrow.counterclockwise") }
                    .disabled(p.isLocked || p.isOriginal)
                    .help("Reset \(p.name)")
            }
            ToolbarItem {
                Menu {
                    Button("Duplicate", action: duplicate)
                    Divider()
                    Button("Delete Profile", role: .destructive, action: delete).disabled(p.isLocked)
                } label: {
                    Label("Profile Actions", systemImage: "ellipsis.circle")
                }
            }
        }
    }
}

/// Parametric band values in fixed, aligned columns.
struct BandGrid: View {
    @Binding var profile: Profile
    @Binding var selected: UUID?
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    Text("On"); Text("Band"); Text("Type"); Text("Frequency"); Text("Gain"); Text("Q"); Color.clear.frame(width: 1, height: 1)
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(Array($profile.bands.enumerated()), id: \.element.id) { i, $band in
                    GridRow {
                        Toggle("On", isOn: $band.enabled).labelsHidden().help("Switch this band off to hear what it was doing")
                        Text("\(i + 1)").monospacedDigit()
                            .foregroundStyle(band.id == selected ? tint : .secondary)
                            .fontWeight(band.id == selected ? .semibold : .regular)
                            .frame(width: 28, alignment: .leading)
                        Picker("Type", selection: $band.type) {
                            ForEach(FilterType.allCases) { Text($0.label).tag($0) }
                        }
                        .labelsHidden().frame(width: 116)
                        NumberField(value: $band.freq, range: 20...20000, unit: "Hz", digits: 0)
                        NumberField(value: $band.gain, range: -15...15, unit: "dB", digits: 1, signed: true)
                            .disabled(!band.type.usesGain).opacity(band.type.usesGain ? 1 : 0.35)
                        NumberField(value: $band.q, range: 0.1...10, unit: "", digits: 2)
                        Button { profile.bands.removeAll { $0.id == band.id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                            .help("Remove Band")
                    }
                    .onTapGesture { selected = band.id }
                }
            }
            Button("Add Band", systemImage: "plus") {
                let band = Band(freq: 1000)
                profile.bands.append(band)
                selected = band.id
            }
            .disabled(profile.bands.count >= EQChain.maxBands)
        }
    }
}

struct NumberField: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let unit: String
    let digits: Int
    var signed = false

    var body: some View {
        HStack(spacing: 4) {
            TextField(unit, value: Binding(get: { value }, set: { value = min(max($0, range.lowerBound), range.upperBound) }),
                      format: .number.precision(.fractionLength(digits)).sign(strategy: signed ? .always(includingZero: false) : .automatic))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 72)
            Text(unit).foregroundStyle(.secondary).frame(width: 20, alignment: .leading)
        }
    }
}

// MARK: - Routing

/// Native pop-up of profiles, each with its colour dot. `noneLabel` adds a "no profile" choice;
/// without it, nil reads as Flat.
struct ProfilePicker: View {
    let store: Store
    @Binding var selection: UUID?
    let noneLabel: String?

    var body: some View {
        Picker("Profile", selection: Binding(
            get: { noneLabel == nil ? store.profile(selection).id : selection },
            set: { selection = $0 })) {
            if let noneLabel {
                Text(noneLabel).tag(UUID?.none)
                Divider()
            }
            ForEach(store.settings.profiles) { p in
                Label { Text(p.name) } icon: { Image(nsImage: Self.dot(store.tint(p.id))) }
                    .tag(UUID?.some(p.id))
            }
        }
        .labelsHidden()
        .fixedSize()
    }

    static func dot(_ color: Color) -> NSImage {
        let img = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { r in
            NSColor(color).setFill(); NSBezierPath(ovalIn: r).fill(); return true
        }
        img.isTemplate = false
        return img
    }
}

struct DevicesView: View {
    @Bindable var store: Store
    let engine: AudioEngine

    var body: some View {
        let devices = AudioEngine.outputDevices()
        Form {
            SwiftUI.Section {
                ForEach(devices.filter { !$0.isVirtual }) { row($0) }
            } header: {
                Text("Connected Devices")
            } footer: {
                Text("Each device remembers its own profile, so plugging in headphones or a DAC switches sound automatically.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            let virtual = devices.filter(\.isVirtual)
            if !virtual.isEmpty {
                SwiftUI.Section("Virtual and Multi-Output") {
                    ForEach(virtual) { row($0) }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Output Devices")
    }

    private func row(_ d: OutputDevice) -> some View {
        LabeledContent {
            ProfilePicker(store: store, selection: $store.settings.deviceProfiles[d.uid], noneLabel: "Flat")
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(d.name)
                    if d.uid == engine.device?.uid { Text("Current output").font(.caption).foregroundStyle(.secondary) }
                }
            } icon: {
                Image(systemName: d.symbol).foregroundStyle(d.uid == engine.device?.uid ? Color.accentColor : .secondary)
                    .frame(width: 22)
            }
        }
    }
}

struct AppsView: View {
    @Bindable var store: Store
    @Local private var running: [String] = []

    var body: some View {
        let custom = store.settings.appProfiles.keys.sorted { AppInfo.name($0).localizedCaseInsensitiveCompare(AppInfo.name($1)) == .orderedAscending }
        let others = running.filter { store.settings.appProfiles[$0] == nil }
        Form {
            SwiftUI.Section {
                if custom.isEmpty {
                    Text("No app has its own profile yet. Choose one below and that app gets its own EQ, separate from the device's.")
                        .foregroundStyle(.secondary)
                }
                ForEach(custom, id: \.self) { row($0) }
            } header: {
                Text("Custom Profiles")
            }
            SwiftUI.Section("Running Apps") {
                ForEach(others, id: \.self) { row($0) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Apps")
        .onAppear(perform: refresh)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refresh() }
    }

    private func row(_ bundle: String) -> some View {
        LabeledContent {
            ProfilePicker(store: store, selection: $store.settings.appProfiles[bundle], noneLabel: "Device Profile")
        } label: {
            Label { Text(AppInfo.name(bundle)) } icon: { Image(nsImage: AppInfo.icon(bundle)).resizable().frame(width: 20, height: 20) }
        }
    }

    private func refresh() {
        running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap(\.bundleIdentifier)
            .filter { AppInfo.url($0) != nil }
            .sorted { AppInfo.name($0).localizedCaseInsensitiveCompare(AppInfo.name($1)) == .orderedAscending }
    }
}
