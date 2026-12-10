import ServiceManagement
import SwiftUI

@main
struct EqualizerApp: App {
    @Local private var store: Store
    @Local private var engine: AudioEngine
    @Local private var hearing: HearingMonitor

    init() {
        let store = Store()
        _store = State(initialValue: store)
        let engine = AudioEngine(store: store)
        _engine = State(initialValue: engine)
        _hearing = State(initialValue: HearingMonitor(store: store))
        Snapshot.runIfRequested(store: store, engine: engine)
    }

    var body: some Scene {
        MenuBarExtra("Equalizer", systemImage: store.settings.enabled ? "slider.vertical.3" : "slider.horizontal.below.square.and.square.filled") {
            MenuView(store: store, engine: engine).environment(hearing)
        }
        .menuBarExtraStyle(.window)

        Window("Equalizer", id: "editor") {
            EditorView(store: store, engine: engine).environment(hearing)
        }
        .defaultSize(width: 820, height: 560)
    }
}

enum LaunchAtLogin {
    static var isOn: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set { try? newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
    }
}

// ponytail: the macOS 27 SDK makes `@State` a macro whose plugin ships only with Xcode.
// The alias picks the plain property wrapper so the CLT-only build works. Drop it once Xcode is installed.
typealias Local = SwiftUI.State
