import AppKit
import SwiftUI

/// Dev tool: `Equalizer --snapshot <dir>` renders the main views to PNGs (light + dark) and quits.
/// Lets the UI be checked without clicking through the menu bar.
@MainActor
enum Snapshot {
    static func runIfRequested(store: Store, engine: AudioEngine) {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        // Render from an unsaved copy with the EQ on and one app expanded, so the user's settings never change.
        let preview = Store()
        preview.persist = false
        preview.settings.enabled = true
        let music = "com.apple.Music"
        if preview.settings.profiles.count > 2 { preview.settings.appProfiles[music] = preview.settings.profiles[2].id }
        preview.settings.appVolumes["com.google.Chrome"] = 0.62
        preview.settings.boost = 4
        preview.settings.profiles[1].parametric = true
        preview.settings.profiles[1].bands.insert(Band(type: .lowCut, freq: 25, q: 0.7), at: 0)
        preview.settings.profiles[1].bands[5].enabled = false
        let store = preview
        let hearing = HearingMonitor(store: preview)
        DispatchQueue.main.async {
            let editor = CGSize(width: 860, height: 580)
            func page(_ s: Section) -> () -> AnyView { { AnyView(EditorView(store: store, engine: engine, initial: s).environment(hearing)) } }
            let shots: [(String, () -> AnyView, CGSize)] = [
                ("menu", { AnyView(MenuView(store: store, engine: engine, previewApps: ["com.google.Chrome", music]).environment(hearing)) }, CGSize(width: 340, height: 0)),
                ("editor-hearing", page(.hearing), CGSize(width: 860, height: 1100)),
                ("editor-devices", page(.devices), editor),
                ("editor-apps", page(.apps), editor),
                ("editor-graphic", page(.profile(store.settings.profiles[2].id)), editor),
                ("editor-parametric", page(.profile(store.settings.profiles[1].id)), CGSize(width: 860, height: 900)),
                ("editor-learn", page(.learn), CGSize(width: 860, height: 1500)),
            ]
            for (name, view, size) in shots {
                for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                    render(view(), size: size, appearance: appearance, to: dir.appendingPathComponent("\(name)-\(suffix).png"))
                }
            }
            NSApp.terminate(nil)
        }
    }

    private static func render(_ view: AnyView, size: CGSize, appearance: NSAppearance.Name, to url: URL) {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let fitting = host.fittingSize
        let frame = CGRect(x: 0, y: 0, width: size.width, height: size.height > 0 ? size.height : fitting.height)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.setFrameOrigin(CGPoint(x: -10000, y: -10000))
        window.orderFrontRegardless()
        host.frame = frame
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        if size.height == 0 { // content loaded on appear: re-measure
            let h = host.fittingSize.height
            window.setContentSize(CGSize(width: size.width, height: h))
            host.frame = CGRect(x: 0, y: 0, width: size.width, height: h)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }
}
