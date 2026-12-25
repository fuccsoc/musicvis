import AppKit
import Foundation
import MusicvisCore
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var settings: AppSettings
    @Published var track: TrackInfo?
    @Published var artworkImage: NSImage?
    @Published var audioStatus: AudioStatus?
    @Published var isSettingsOpen = false
    @Published var isFullscreen = false

    let audioService = AudioCaptureService()
    private let settingsStore = SettingsStore()
    private let nowPlayingManager = NowPlayingManager()
    private var artworkCache: ArtworkCache!
    private var lyricsService: LyricsService!

    private var sources: [SourceName: SourceTrack] = [:]
    private var loadedArtworkPath: String?
    private var lastLoggedLyric = ""
    private var debugLyricsTimer: Timer?

    var onWindowSettingsChanged: ((AppSettings) -> Void)?
    var onToggleFullscreenRequested: (() -> Void)?

    private var isDebugLyrics: Bool {
        ProcessInfo.processInfo.environment["MUSICVIS_DEBUG_LYRICS"] == "1"
    }

    init() {
        let initial = settingsStore.load()
        self.settings = initial
        self.isFullscreen = initial.fullscreen

        self.artworkCache = ArtworkCache { [weak self] in
            Task { @MainActor [weak self] in
                await self?.refreshCurrentTrack()
            }
        }
        self.lyricsService = LyricsService(onLyricsResolved: { [weak self] _, _ in
            Task { @MainActor [weak self] in
                await self?.refreshCurrentTrack()
            }
        })
    }

    func start() {
        artworkCache.pruneCache()

        nowPlayingManager.onSourceEvent = { [weak self] event in
            self?.applySourceEvent(event)
        }
        nowPlayingManager.start()

        audioService.onStatusChange = { [weak self] status in
            Task { @MainActor [weak self] in
                self?.audioStatus = status
            }
        }
        audioService.start()

        if isDebugLyrics {
            debugLyricsTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.logCurrentDebugLyricIfNeeded()
                }
            }
        }
    }

    func stop() {
        debugLyricsTimer?.invalidate()
        debugLyricsTimer = nil
        nowPlayingManager.stop()
        audioService.stop()
    }

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        var next = settings
        mutate(&next)
        guard next != settings else { return }
        settings = next
        settingsStore.save(next)
        onWindowSettingsChanged?(next)
    }

    func syncFullscreenFromWindow(_ fullscreen: Bool) {
        isFullscreen = fullscreen
        if settings.fullscreen != fullscreen {
            settings.fullscreen = fullscreen
            settingsStore.save(settings)
        }
    }

    func toggleFullscreen() {
        onToggleFullscreenRequested?()
    }

    func toggleAlwaysOnTop() {
        updateSettings { $0.alwaysOnTop.toggle() }
    }

    func toggleClickThrough() {
        updateSettings { $0.clickThrough.toggle() }
    }

    func restartAudioCapture() {
        audioService.restart()
    }

    func openAudioCaptureSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AudioCapture",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture"
        ]
        for raw in urls {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    // MARK: - Now Playing

    private func applySourceEvent(_ event: SourceEvent) {
        let previous = sources[event.source]
        var nextTrack = event.track
        // Keep embedded artwork sticky for subsequent updates of the same track.
        if let incoming = nextTrack,
           let previous,
           previous.id == incoming.id,
           incoming.artworkDataBase64 == nil,
           let prevArtwork = previous.artworkDataBase64 {
            nextTrack = SourceTrack(
                id: incoming.id,
                title: incoming.title,
                artist: incoming.artist,
                album: incoming.album,
                sourceName: incoming.sourceName,
                duration: incoming.duration,
                position: incoming.position,
                positionTimestamp: incoming.positionTimestamp,
                playbackState: incoming.playbackState,
                artworkDataBase64: prevArtwork,
                artworkMimeType: previous.artworkMimeType,
                artworkUrl: incoming.artworkUrl ?? previous.artworkUrl
            )
        }

        if let nextTrack {
            sources[event.source] = nextTrack
        } else {
            sources.removeValue(forKey: event.source)
        }

        MusicvisLogger.debug(
            "metadata",
            nextTrack.map {
                "\(event.source.rawValue) track=\"\($0.artist) - \($0.title)\" position=\(String(format: "%.2f", $0.position)) state=\($0.playbackState.rawValue)"
            } ?? "\(event.source.rawValue) no-track"
        )

        Task {
            await refreshCurrentTrack()
        }
    }

    private func refreshCurrentTrack() async {
        guard let selected = TrackSelector.selectTrack(spotify: sources[.spotify], system: sources[.mediaRemote]) else {
            if track != nil {
                track = nil
            }
            updateArtworkImage(path: nil)
            return
        }

        let query = LyricsQuery(
            artist: selected.artist,
            title: selected.title,
            album: selected.album,
            duration: selected.duration
        )
        let cachedLyrics = await lyricsService.cachedLyrics(for: query)
        await lyricsService.refreshLyrics(for: query)

        let artworkPath = artworkCache.resolveArtworkPath(for: selected)
        let nextTrack = TrackInfo(
            id: selected.id,
            title: selected.title,
            artist: selected.artist,
            album: selected.album,
            sourceName: selected.sourceName,
            duration: selected.duration,
            position: selected.position,
            playbackState: selected.playbackState,
            artworkPath: artworkPath,
            lyricLines: cachedLyrics,
            positionUpdatedAt: selected.positionTimestamp
        )

        if track != nextTrack {
            track = nextTrack
            MusicvisLogger.debug(
                "track",
                "emit track=\"\(nextTrack.artist) - \(nextTrack.title)\" position=\(String(format: "%.2f", nextTrack.position))"
            )
        }

        updateArtworkImage(path: artworkPath)
        logCurrentDebugLyricIfNeeded()
    }

    private func updateArtworkImage(path: String?) {
        guard path != loadedArtworkPath else { return }
        loadedArtworkPath = path
        guard let path else {
            artworkImage = nil
            return
        }
        artworkImage = NSImage(contentsOfFile: path)
    }

    private func logCurrentDebugLyricIfNeeded() {
        guard isDebugLyrics, let track else { return }
        let nowMs = Date().timeIntervalSince1970 * 1000
        let elapsed = track.playbackState == .playing ? max(0, nowMs - track.positionUpdatedAt) / 1000.0 : 0
        let line = LyricsParser.lyricLineAt(track.lyricLines, position: track.position + elapsed)
        guard line != lastLoggedLyric else { return }
        lastLoggedLyric = line
        let escaped = line.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        MusicvisLogger.log("info", "lyric=\"\(escaped)\"")
    }
}
