import Foundation

public enum MusicvisLogger {
    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let lock = NSLock()

    public static func isDebugEnabled(envKey: String = "MUSICVIS_DEBUG") -> Bool {
        let env = ProcessInfo.processInfo.environment
        return env["MUSICVIS_DEBUG"] == "1" || env[envKey] == "1"
    }

    public static var isLyricsOnlyDebug: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["MUSICVIS_DEBUG_LYRICS"] == "1" && env["MUSICVIS_DEBUG"] != "1"
    }

    public static func log(_ level: String, _ message: String) {
        lock.lock()
        let timestamp = isoFormatter.string(from: Date())
        fputs("[\(timestamp)] [\(level)] \(message)\n", stderr)
        fflush(stderr)
        lock.unlock()
    }

    public static func debug(_ scope: String, _ message: String, envKey: String = "MUSICVIS_DEBUG") {
        guard isDebugEnabled(envKey: envKey) else {
            return
        }
        log("info", "debug:\(scope) \(message)")
    }
}
