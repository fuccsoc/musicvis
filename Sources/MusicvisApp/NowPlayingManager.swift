import AppKit
import Foundation
import MediaRemoteAdapter
import MusicvisCore

/// Lightweight listener for bundled `.app` builds that resolves `run.pl` from
/// `Contents/Resources/MediaRemoteAdapter_MediaRemoteAdapter.bundle` and the dylib from
/// `Contents/Frameworks/MediaRemoteAdapter.framework` instead of SwiftPM's build-path `Bundle.module`.
private final class BundledMediaRemoteListener: @unchecked Sendable {
    private let scriptPath: String
    private let libraryPath: String
    private var process: Process?
    private var dataBuffer = Data()
    private var eventCount = 0
    private let restartThreshold = 100
    private let lock = NSLock()
    private var stopped = false

    var onTrackInfoReceived: ((MediaRemoteAdapter.TrackInfo?) -> Void)?
    var onListenerTerminated: (() -> Void)?
    var onDecodingError: ((Error, Data) -> Void)?

    init?(bundle: Bundle = .main) {
        guard let resourceURL = bundle.resourceURL,
              let frameworksURL = bundle.privateFrameworksURL else {
            return nil
        }
        let script = resourceURL
            .appendingPathComponent("MediaRemoteAdapter_MediaRemoteAdapter.bundle", isDirectory: true)
            .appendingPathComponent("run.pl")
        let dylib = frameworksURL
            .appendingPathComponent("MediaRemoteAdapter.framework", isDirectory: true)
            .appendingPathComponent("MediaRemoteAdapter")
        guard FileManager.default.fileExists(atPath: script.path),
              FileManager.default.fileExists(atPath: dylib.path) else {
            return nil
        }
        self.scriptPath = script.path
        self.libraryPath = dylib.path
    }

    func startListening() {
        lock.withLock {
            guard process == nil else { return }
            stopped = false
            eventCount = 0
            dataBuffer.removeAll()
        }
        spawnProcess()
    }

    func stopListening() {
        let proc: Process? = lock.withLock {
            stopped = true
            let current = process
            process = nil
            dataBuffer.removeAll()
            return current
        }
        (proc?.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        proc?.terminate()
    }

    private func spawnProcess() {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        proc.arguments = [scriptPath, libraryPath, "loop"]
        let outputPipe = Pipe()
        proc.standardOutput = outputPipe

        outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            guard let self else { return }
            let incoming = handle.availableData
            if incoming.isEmpty {
                handle.readabilityHandler = nil
                return
            }

            let lines: [Data] = self.lock.withLock {
                self.dataBuffer.append(incoming)
                var extracted: [Data] = []
                let newline = Data([0x0A])
                while let range = self.dataBuffer.firstRange(of: newline) {
                    extracted.append(self.dataBuffer.subdata(in: 0..<range.lowerBound))
                    self.dataBuffer.removeSubrange(0..<range.upperBound)
                }
                return extracted
            }

            let nilMarker = Data("NIL".utf8)
            for lineData in lines where !lineData.isEmpty {
                if lineData == nilMarker {
                    DispatchQueue.main.async { [weak self] in
                        self?.onTrackInfoReceived?(nil)
                    }
                    continue
                }
                let shouldRestart = self.lock.withLock { () -> Bool in
                    self.eventCount += 1
                    return self.eventCount >= self.restartThreshold
                }
                do {
                    let trackInfo = try JSONDecoder().decode(MediaRemoteAdapter.TrackInfo.self, from: lineData)
                    DispatchQueue.main.async { [weak self] in
                        self?.onTrackInfoReceived?(trackInfo)
                        if shouldRestart {
                            self?.restartProcess()
                        }
                    }
                } catch {
                    DispatchQueue.main.async { [weak self] in
                        self?.onDecodingError?(error, lineData)
                    }
                }
            }
        }

        proc.terminationHandler = { [weak self] _ in
            guard let self else { return }
            let shouldNotify: Bool = self.lock.withLock {
                if self.process === proc {
                    self.process = nil
                }
                return !self.stopped && self.eventCount > 0
            }
            if shouldNotify {
                DispatchQueue.main.async { [weak self] in
                    self?.onListenerTerminated?()
                }
            }
        }

        lock.withLock {
            process = proc
        }
        do {
            try proc.run()
        } catch {
            MusicvisLogger.log("warn", "Failed to start bundled MediaRemote listener: \(error.localizedDescription)")
            lock.withLock {
                process = nil
            }
        }
    }

    private func restartProcess() {
        let old: Process? = lock.withLock {
            guard !stopped else { return nil }
            let current = process
            process = nil
            eventCount = 0
            dataBuffer.removeAll()
            return current
        }
        (old?.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        old?.terminate()
        spawnProcess()
    }
}

/// In-process now-playing manager combining MediaRemoteAdapter and Spotify's
/// direct AppleScript + DistributedNotificationCenter workaround.
@MainActor
final class NowPlayingManager {
    private nonisolated static let spotifyBundleIdentifier = "com.spotify.client"
    private static let spotifyResyncInterval: TimeInterval = 2.0

    var onSourceEvent: ((SourceEvent) -> Void)?

    private let bundledMediaListener = BundledMediaRemoteListener()
    private lazy var mediaController = MediaController()
    private var lastMediaRemoteArtworkKey = ""

    private let spotifyScript = NSAppleScript(source: """
    tell application id "com.spotify.client"
      set t to current track
      return {id of t, name of t, artist of t, album of t, duration of t, player position, (player state as string), artwork url of t}
    end tell
    """)
    private var isSpotifyPlaying = false
    private var hasSpotifyTrack = false
    private var lastSpotifyScriptError = ""
    private var lastSpotifyRefreshAt: TimeInterval = 0
    private var spotifyResyncTimer: Timer?
    private var distributedObserver: NSObjectProtocol?
    private var workspaceObserver: NSObjectProtocol?

    private var spotifyDirectEnabled: Bool {
        ProcessInfo.processInfo.environment["MUSICVIS_SPOTIFY_DIRECT"] != "0"
    }

    func start() {
        // Spotify first so its synchronous initial read lands before MediaRemote's
        // (often stale) Spotify session, preventing a wrong-position flash.
        if spotifyDirectEnabled {
            startSpotifySource()
        }
        startMediaRemoteSource()
    }

    func stop() {
        spotifyResyncTimer?.invalidate()
        spotifyResyncTimer = nil
        if let distributedObserver {
            DistributedNotificationCenter.default().removeObserver(distributedObserver)
            self.distributedObserver = nil
        }
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
        if let bundledMediaListener {
            bundledMediaListener.stopListening()
        } else {
            mediaController.stopListening()
        }
    }

    private func epochMillis() -> Double {
        Date().timeIntervalSince1970 * 1000
    }

    private func parsePlaybackState(_ raw: String?) -> PlaybackState {
        switch raw?.lowercased() {
        case "playing":
            return .playing
        case "stopped":
            return .stopped
        default:
            return .paused
        }
    }

    // MARK: - MediaRemote

    private func startMediaRemoteSource() {
        let onTrack: (MediaRemoteAdapter.TrackInfo?) -> Void = { [weak self] trackInfo in
            Task { @MainActor [weak self] in
                self?.handleMediaRemoteTrack(trackInfo)
            }
        }
        let onDecodeError: (Error, Data) -> Void = { error, _ in
            MusicvisLogger.debug("metadata", "mediaremote decode failed error=\"\(error.localizedDescription)\"")
        }

        if let bundledMediaListener {
            bundledMediaListener.onTrackInfoReceived = onTrack
            bundledMediaListener.onListenerTerminated = { [weak self] in
                MusicvisLogger.debug("metadata", "mediaremote listener terminated, restarting")
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    self?.bundledMediaListener?.startListening()
                }
            }
            bundledMediaListener.onDecodingError = onDecodeError
            bundledMediaListener.startListening()
            return
        }

        mediaController.onTrackInfoReceived = onTrack
        mediaController.onListenerTerminated = { [weak self] in
            MusicvisLogger.debug("metadata", "mediaremote listener terminated, restarting")
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                self?.mediaController.startListening()
            }
        }
        mediaController.onDecodingError = onDecodeError
        mediaController.startListening()
    }

    private func handleMediaRemoteTrack(_ trackInfo: MediaRemoteAdapter.TrackInfo?) {
        guard let payload = trackInfo?.payload, let title = payload.title, !title.isEmpty else {
            lastMediaRemoteArtworkKey = ""
            onSourceEvent?(SourceEvent(source: .mediaRemote, track: nil))
            return
        }

        let artist = payload.artist ?? ""
        let album = payload.album ?? ""
        let id = [payload.bundleIdentifier ?? "", title, artist, album].joined(separator: "::")
        let elapsed = max(0, (payload.elapsedTimeMicros ?? 0) / 1_000_000)
        let duration = max(0, (payload.durationMicros ?? 0) / 1_000_000)
        let timestamp = payload.timestampEpochMicros.map { $0 / 1000 } ?? epochMillis()
        let sourceName = payload.applicationName ?? payload.bundleIdentifier ?? "System audio"
        let state: PlaybackState = payload.isPlaying == true ? .playing : .paused

        var artworkBase64: String?
        var artworkMime: String?
        if let artwork = payload.artworkDataBase64, !artwork.isEmpty {
            let artworkKey = "\(id)#\(artwork.count)"
            if artworkKey != lastMediaRemoteArtworkKey {
                lastMediaRemoteArtworkKey = artworkKey
                artworkBase64 = artwork
                artworkMime = payload.artworkMimeType
            }
        }

        let sourceTrack = SourceTrack(
            id: id,
            title: title,
            artist: artist,
            album: album,
            sourceName: sourceName,
            duration: duration,
            position: elapsed,
            positionTimestamp: timestamp,
            playbackState: state,
            artworkDataBase64: artworkBase64,
            artworkMimeType: artworkMime
        )
        onSourceEvent?(SourceEvent(source: .mediaRemote, track: sourceTrack))

        if spotifyDirectEnabled && payload.bundleIdentifier == Self.spotifyBundleIdentifier {
            refreshSpotifyIfNeeded()
        }
    }

    // MARK: - Spotify Direct

    private var isSpotifyRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Self.spotifyBundleIdentifier).isEmpty
    }

    private func startSpotifySource() {
        distributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let userInfo = notification.userInfo
            Task { @MainActor [weak self] in
                MusicvisLogger.debug("metadata", "spotify notification")
                self?.refreshSpotify(userInfo: userInfo)
            }
        }

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier == Self.spotifyBundleIdentifier {
                Task { @MainActor [weak self] in
                    self?.publishSpotify(nil)
                }
            }
        }

        spotifyResyncTimer = Timer.scheduledTimer(withTimeInterval: Self.spotifyResyncInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isSpotifyPlaying else { return }
                self.refreshSpotify(userInfo: nil)
            }
        }

        refreshSpotify(userInfo: nil)
    }

    private func refreshSpotifyIfNeeded() {
        let now = Date().timeIntervalSinceReferenceDate
        if now - lastSpotifyRefreshAt < 0.25 {
            return
        }
        refreshSpotify(userInfo: nil)
    }

    private func refreshSpotify(userInfo: [AnyHashable: Any]?) {
        lastSpotifyRefreshAt = Date().timeIntervalSinceReferenceDate
        guard isSpotifyRunning else {
            publishSpotify(nil)
            return
        }
        if let track = querySpotifyScript() ?? userInfo.flatMap(spotifyTrackFromNotification) {
            publishSpotify(track)
        }
    }

    private func querySpotifyScript() -> SourceTrack? {
        var error: NSDictionary?
        guard let result = spotifyScript?.executeAndReturnError(&error), result.numberOfItems >= 8 else {
            let message = (error?[NSAppleScript.errorMessage] as? String) ?? "no result"
            if message != lastSpotifyScriptError {
                lastSpotifyScriptError = message
                MusicvisLogger.log("warn", "Spotify AppleScript failed: \(message)")
            }
            return nil
        }
        lastSpotifyScriptError = ""

        func string(_ index: Int) -> String {
            result.atIndex(index)?.stringValue ?? ""
        }
        func number(_ index: Int) -> Double {
            result.atIndex(index)?.doubleValue ?? 0
        }

        let title = string(2)
        guard !title.isEmpty else { return nil }
        let artworkURL = string(8)
        return SourceTrack(
            id: string(1).isEmpty ? "Spotify::\(title)::\(string(3))" : string(1),
            title: title,
            artist: string(3),
            album: string(4),
            sourceName: "Spotify",
            duration: max(0, number(5) / 1000.0),
            position: max(0, number(6)),
            positionTimestamp: epochMillis(),
            playbackState: parsePlaybackState(string(7)),
            artworkUrl: artworkURL.isEmpty ? nil : artworkURL
        )
    }

    private func spotifyTrackFromNotification(_ userInfo: [AnyHashable: Any]) -> SourceTrack? {
        guard let title = userInfo["Name"] as? String, !title.isEmpty else {
            return nil
        }
        let artist = userInfo["Artist"] as? String ?? ""
        let id = (userInfo["Track ID"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Spotify::\(title)::\(artist)"
        return SourceTrack(
            id: id,
            title: title,
            artist: artist,
            album: userInfo["Album"] as? String ?? "",
            sourceName: "Spotify",
            duration: max(0, ((userInfo["Duration"] as? NSNumber)?.doubleValue ?? 0) / 1000.0),
            position: max(0, (userInfo["Playback Position"] as? NSNumber)?.doubleValue ?? 0),
            positionTimestamp: epochMillis(),
            playbackState: parsePlaybackState(userInfo["Player State"] as? String)
        )
    }

    private func publishSpotify(_ track: SourceTrack?) {
        isSpotifyPlaying = track?.playbackState == .playing
        if track == nil && !hasSpotifyTrack {
            return
        }
        hasSpotifyTrack = track != nil
        onSourceEvent?(SourceEvent(source: .spotify, track: track))
    }
}
