import AppKit
import CoreAudio
import Observation

struct OutputDevice: Identifiable, Hashable {
    let id: AudioObjectID
    let uid: String
    let name: String
    let transport: UInt32

    var isVirtual: Bool { [kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeVirtual].contains(transport) }

    var symbol: String {
        if name.localizedCaseInsensitiveContains("headphone") { return "headphones" }
        return switch transport {
        case kAudioDeviceTransportTypeBuiltIn: "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "headphones"
        case kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeThunderbolt: "hifispeaker"
        case kAudioDeviceTransportTypeAirPlay: "airplayaudio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: "tv"
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeVirtual: "square.stack.3d.up"
        default: "speaker.wave.2"
        }
    }
}

/// Routes system audio through per-app and per-device EQ using Core Audio process taps:
/// every tap is muted at the source, filtered in our IOProc, summed, and played on the
/// default output device through a private aggregate device.
@Observable @MainActor
final class AudioEngine {
    private(set) var device: OutputDevice?
    private(set) var error: String?
    private(set) var running = false
    /// Hold-to-compare: play everything unequalized (volumes, boost and balance stay).
    var bypass = false { didSet { if bypass != oldValue { sync() } } }
    /// Number of visible analyzers. While any is on screen the engine runs even when everything is flat.
    var watchers = 0 { didSet { if (watchers > 0) != (oldValue > 0) { sync() } } }
    @ObservationIgnored let master = Master()
    @ObservationIgnored lazy var spectrum = Spectrum(master: master)

    @ObservationIgnored private let store: Store
    @ObservationIgnored private var aggregate = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var procID: AudioDeviceIOProcID?
    @ObservationIgnored private var taps: [AudioObjectID] = []
    @ObservationIgnored private var chains: [EQChain] = [] // [0] = everything else, then one per tapped app
    @ObservationIgnored private var sampleRate = 48000.0
    @ObservationIgnored private var key = ""
    @ObservationIgnored private let heartbeat = Heartbeat()
    @ObservationIgnored private var watchdog: Timer?
    @ObservationIgnored private var lastBeat = -1
    @ObservationIgnored private var retries = 0
    @ObservationIgnored private var retryAt = Date.distantPast
    @ObservationIgnored private var deviceListeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    init(store: Store) {
        self.store = store
        store.onChange = { [weak self] in self?.sync() }
        for sel in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyProcessObjectList] {
            var addr = Self.address(sel)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.sync() }
            }
        }
        sync()
    }

    /// Tears the engine down and builds it again from current settings.
    private func rebuild(_ why: String) {
        Log.write("recover: \(why)")
        key = ""
        sync()
    }

    /// Cheap to call often: only rebuilds when device or tapped apps change, otherwise just updates coefficients.
    func sync() {
        let previous = device
        device = Self.defaultOutput()
        if previous?.id != device?.id || previous?.uid != device?.uid {
            Log.write("default output: \(previous?.name ?? "none")#\(previous?.id ?? 0) -> \(device?.name ?? "none")#\(device?.id ?? 0)")
        }
        guard store.settings.enabled, let device else { return stop(store.settings.enabled ? "no output device" : "turned off") }

        // Apps with their own profile or volume get their own tap (helpers match by bundle-ID prefix).
        var groups: [(bundle: String, procs: [AudioObjectID])] = []
        let procs = Self.processes()
        let own = Set(store.settings.appProfiles.keys).union(store.settings.appVolumes.keys)
        for bundle in own.sorted() {
            let ids = procs.filter { $0.bundle == bundle || $0.bundle.hasPrefix(bundle + ".") }.map(\.id)
            if !ids.isEmpty { groups.append((bundle, ids)) }
        }
        let deviceProfile = store.settings.deviceProfiles[device.uid]
        let profileIDs = [deviceProfile] + groups.map { store.settings.appProfiles[$0.bundle] ?? deviceProfile }
        let volumes = [1.0] + groups.map { store.settings.appVolumes[$0.bundle] ?? 1 }

        // Everything flat at full volume: tear down entirely, costs nothing.
        let s = store.settings
        if profileIDs.allSatisfy({ store.profile($0).isFlat }) && volumes.allSatisfy({ $0 == 1 })
            && s.boost == 0 && s.balance == 0 && s.reverbMix == 0 && watchers == 0 { return stop("all flat at 100%") }

        let newKey = "\(device.uid)|" + groups.map { "\($0.bundle)=\($0.procs)" }.joined(separator: ",")
        if newKey != key || !running {
            Log.write("rebuild: device=\(device.name) id=\(device.id) apps=[\(groups.map { "\($0.bundle)\($0.procs)" }.joined(separator: " "))] reason=\(running ? "key changed" : "not running")")
            stop("rebuild")
            start(device: device, groups: groups.map(\.procs))
            key = newKey
        }
        master.update(boostDB: s.boost, balance: s.balance, sampleRate: sampleRate)
        master.reverb.update(room: s.reverbRoom, damping: s.reverbDamp, mix: bypass ? 0 : s.reverbMix, sampleRate: sampleRate)
        for (i, id) in profileIDs.enumerated() where i < chains.count {
            chains[i].update(bypass ? Profile.presets[0] : store.profile(id), sampleRate: sampleRate, volume: volumes[i])
        }
    }

    private func start(device: OutputDevice, groups: [[AudioObjectID]]) {
        error = nil
        let own = Self.ownProcessObject()
        let descs = [CATapDescription(stereoGlobalTapButExcludeProcesses: [own].compactMap { $0 } + groups.flatMap { $0 })]
            + groups.map { CATapDescription(stereoMixdownOfProcesses: $0) }

        var tapList: [[String: Any]] = []
        for desc in descs {
            desc.muteBehavior = .mutedWhenTapped
            desc.isPrivate = true
            var tap = AudioObjectID(kAudioObjectUnknown)
            let st = AudioHardwareCreateProcessTap(desc, &tap)
            guard st == noErr else {
                return fail("Couldn't capture audio. Allow Equalizer in System Settings › Privacy & Security › Screen & System Audio Recording.")
            }
            // A busy coreaudiod (e.g. right after a call reconfigures the device) times out and returns
            // noErr with no tap. Running on that would play the app untouched at full volume.
            guard tap != kAudioObjectUnknown else { return retryLater("audio system busy, tap not created") }
            taps.append(tap)
            tapList.append([kAudioSubTapUIDKey: desc.uuid.uuidString, kAudioSubTapDriftCompensationKey: true])
        }

        let dict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Equalizer",
            kAudioAggregateDeviceUIDKey: "dev.local.Equalizer.aggregate." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: device.uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: device.uid]],
            kAudioAggregateDeviceTapListKey: tapList,
        ]
        guard AudioHardwareCreateAggregateDevice(dict as CFDictionary, &aggregate) == noErr else {
            return fail("Couldn't open \(device.name).")
        }
        guard aggregate != kAudioObjectUnknown else { return retryLater("audio system busy, device not created") }
        sampleRate = Self.get(aggregate, kAudioDevicePropertyNominalSampleRate, Float64(48000))

        chains = descs.map { _ in EQChain() }
        let rt = chains, tapCount = descs.count, beat = heartbeat, master = master
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregate, nil) { _, inData, _, outData, _ in
            beat.count.wrappingAdd(1, ordering: .relaxed)
            Self.render(rt, master: master, tapCount: tapCount, input: inData, output: outData)
        }
        guard status == noErr, AudioDeviceStart(aggregate, procID) == noErr else { return fail("Couldn't start audio.") }
        running = true
        Log.write("started: aggregate=\(aggregate) taps=\(taps) rate=\(sampleRate) own=\(own.map(String.init) ?? "nil")")
        watch(device: device)
    }

    // MARK: - Health: if audio stops flowing, taps go unread and apps play unprocessed at full volume.

    /// Every 2 s: no IO callbacks since the last check means the device stopped underneath us
    /// (seen after calls). Rebuild, backing off 2→4→8→16→30 s if it keeps failing.
    private func watch(device: OutputDevice) {
        lastBeat = -1
        watchdog = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.running else { return }
                let n = self.heartbeat.count.load(ordering: .relaxed)
                defer { self.lastBeat = n }
                guard self.lastBeat >= 0 else { return }
                if n != self.lastBeat {
                    if self.retries > 0 { Log.write("healthy again after \(self.retries) rebuild(s)") }
                    self.retries = 0
                    return
                }
                Log.write("STALL: no IO callbacks for 2s, aggregate isRunning=\(Self.get(self.aggregate, kAudioDevicePropertyDeviceIsRunning, UInt32(0)))")
                guard Date() >= self.retryAt else { return }
                self.retries += 1
                self.retryAt = Date().addingTimeInterval(min(30, 2 * pow(2, Double(self.retries - 1))))
                self.rebuild("audio stalled (attempt \(self.retries))")
            }
        }
        let watched: [(AudioObjectID, AudioObjectPropertySelector, AudioObjectPropertyScope, String)] = [
            (device.id, kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal, "device alive"),
            (device.id, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, "device sample rate"),
            (device.id, kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput, "device output streams"),
            (device.id, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput, "device input streams"),
            (aggregate, kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal, "aggregate alive"),
            (aggregate, kAudioDevicePropertyDeviceIsRunning, kAudioObjectPropertyScopeGlobal, "aggregate running"),
            (aggregate, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, "aggregate sample rate"),
        ]
        for (obj, sel, scope, label) in watched {
            var addr = Self.address(sel, scope: scope)
            let agg = aggregate
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                MainActor.assumeIsolated {
                    let rate = Self.get(obj, kAudioDevicePropertyNominalSampleRate, Float64(0))
                    Log.write("event: \(label) changed (rate now \(rate))")
                    guard let self, self.aggregate == agg else { return }
                    if obj == agg, sel == kAudioDevicePropertyDeviceIsAlive, Self.get(agg, sel, UInt32(1)) == 0 {
                        self.rebuild("aggregate died")
                    } else if obj == agg, sel == kAudioDevicePropertyNominalSampleRate, rate > 0, rate != self.sampleRate {
                        self.sampleRate = rate // filters were designed for the old rate
                        self.sync()
                    }
                }
            }
            if AudioObjectAddPropertyListenerBlock(obj, &addr, .main, block) == noErr { deviceListeners.append((obj, addr, block)) }
        }
    }

    /// IO thread. Taps are the last `tapCount` input streams of the aggregate (after any device inputs).
    // ponytail: assumes float32 interleaved stereo taps and float32 interleaved output, which is what
    // Core Audio hands aggregates today. Add format checks if a device ever shows up otherwise.
    private nonisolated static func render(_ chains: [EQChain], master: Master, tapCount: Int,
                                           input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>) {
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outs = UnsafeMutableAudioBufferListPointer(output)
        for buf in outs { if let d = buf.mData { memset(d, 0, Int(buf.mDataByteSize)) } }
        guard let out = outs.first, let od = out.mData?.assumingMemoryBound(to: Float.self), ins.count >= tapCount else { return }
        let outCh = Int(max(out.mNumberChannels, 1))
        let outFrames = Int(out.mDataByteSize) / (4 * outCh)
        for i in 0..<tapCount {
            let buf = ins[ins.count - tapCount + i]
            guard buf.mNumberChannels == 2, let d = buf.mData else { continue }
            let frames = min(outFrames, Int(buf.mDataByteSize) / 8)
            chains[i].process(d.assumingMemoryBound(to: Float.self), frames: frames, into: od, outCh: outCh)
        }
        master.process(od, frames: outFrames, ch: outCh)
        for s in 0..<(outFrames * outCh) { od[s] = min(max(od[s], -1), 1) } // safety net behind the limiter
    }

    func stop(_ reason: String) {
        watchdog?.invalidate(); watchdog = nil
        for (obj, addr, block) in deviceListeners {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(obj, &a, .main, block)
        }
        deviceListeners = []
        if running || aggregate != kAudioObjectUnknown { Log.write("stopped: \(reason) aggregate=\(aggregate)") }
        if aggregate != kAudioObjectUnknown {
            AudioDeviceStop(aggregate, procID)
            if let procID { AudioDeviceDestroyIOProcID(aggregate, procID) }
            AudioHardwareDestroyAggregateDevice(aggregate)
        }
        taps.forEach { AudioHardwareDestroyProcessTap($0) }
        taps = []; chains = []; procID = nil; key = ""
        aggregate = AudioObjectID(kAudioObjectUnknown)
        running = false
    }

    /// Tear down and try again shortly, backing off 1→2→4→8→16→30 s. Leaves no half-built engine behind.
    private func retryLater(_ why: String) {
        stop("retry")
        retries += 1
        let delay = min(30, pow(2, Double(retries - 1)))
        Log.write("retry in \(delay)s: \(why) (attempt \(retries))")
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated { self?.sync() }
        }
    }

    private func fail(_ message: String) { stop("failed"); error = message; Log.write("FAIL: \(message)") }

    // MARK: - Core Audio queries

    static func address(_ sel: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func get<T: BitwiseCopyable>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ fallback: T) -> T {
        var addr = address(sel), value = fallback, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value) == noErr ? value : fallback
    }

    static func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var addr = address(sel), size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var ref: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &ref) == noErr else { return nil }
        return ref?.takeRetainedValue() as String?
    }

    static func ids(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> [AudioObjectID] {
        var addr = address(sel), size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(obj, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / 4)
        return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &ids) == noErr ? ids : []
    }

    static func device(_ id: AudioObjectID) -> OutputDevice? {
        guard let uid = string(id, kAudioDevicePropertyDeviceUID), !uid.hasPrefix("dev.local.Equalizer") else { return nil }
        return OutputDevice(id: id, uid: uid, name: string(id, kAudioObjectPropertyName) ?? uid,
                            transport: get(id, kAudioDevicePropertyTransportType, UInt32(0)))
    }

    static func defaultOutput() -> OutputDevice? {
        device(get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)))
    }

    static func outputDevices() -> [OutputDevice] {
        ids(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices).filter { id in
            var addr = address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput), size = UInt32(0)
            return AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr && size > 0
        }.compactMap(device)
    }

    static func processes() -> [(id: AudioObjectID, bundle: String)] {
        ids(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList).compactMap { id in
            string(id, kAudioProcessPropertyBundleID).map { (id, $0) }
        }
    }

    /// Bundle IDs of running apps that are producing audio right now (helper processes map to their app).
    // ponytail: matches helpers by bundle-ID prefix, so Safari (audio comes from com.apple.WebKit.GPU) isn't detected.
    static func playingApps() -> [String] {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleIdentifier)
        var out: [String] = []
        for p in processes() where get(p.id, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0 {
            if let app = apps.first(where: { p.bundle == $0 || p.bundle.hasPrefix($0 + ".") }),
               app != Bundle.main.bundleIdentifier, !out.contains(app) { out.append(app) }
        }
        return out
    }

    static func ownProcessObject() -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = getpid(), obj = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        let ok = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                            UInt32(MemoryLayout<pid_t>.size), &pid, &size, &obj) == noErr
        return ok && obj != kAudioObjectUnknown ? obj : nil
    }
}
