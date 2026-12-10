import Foundation
import Synchronization

/// Plain-text diagnostics at ~/Library/Logs/Equalizer.log (main thread only). Reset when it passes 1 MB.
enum Log {
    private static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Equalizer.log")
    private static let handle: FileHandle? = {
        let fm = FileManager.default
        if let size = try? fm.attributesOfItem(atPath: url.path)[.size] as? Int, size > 1_000_000 { try? fm.removeItem(at: url) }
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
        let h = try? FileHandle(forWritingTo: url)
        _ = try? h?.seekToEnd()
        return h
    }()
    private static let stamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()

    static func write(_ message: String) {
        handle?.write(Data("\(stamp.string(from: Date())) \(message)\n".utf8))
    }
}

/// Counts IO callbacks so the main thread can tell when audio stopped flowing.
final class Heartbeat: @unchecked Sendable {
    let count = Atomic<Int>(0)
}
