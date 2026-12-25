import Foundation

public enum PlaybackState: String, Codable, Equatable, Sendable {
    case playing
    case paused
    case stopped
}

public struct TimedLyricLine: Codable, Equatable, Sendable {
    public let time: Double
    public let text: String

    public init(time: Double, text: String) {
        self.time = time
        self.text = text
    }
}

public struct LyricMatch: Equatable, Sendable {
    public let index: Int
    public let text: String

    public init(index: Int, text: String) {
        self.index = index
        self.text = text
    }
}

public struct TrackInfo: Equatable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let album: String
    public let sourceName: String
    public let duration: Double
    public let position: Double
    public let playbackState: PlaybackState
    public let artworkPath: String?
    public let lyricLines: [TimedLyricLine]
    /// Epoch milliseconds when `position` was sampled.
    public let positionUpdatedAt: Double

    public init(
        id: String,
        title: String,
        artist: String,
        album: String,
        sourceName: String,
        duration: Double,
        position: Double,
        playbackState: PlaybackState,
        artworkPath: String?,
        lyricLines: [TimedLyricLine],
        positionUpdatedAt: Double
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.sourceName = sourceName
        self.duration = duration
        self.position = position
        self.playbackState = playbackState
        self.artworkPath = artworkPath
        self.lyricLines = lyricLines
        self.positionUpdatedAt = positionUpdatedAt
    }
}

public enum SourceName: String, Codable, Equatable, Sendable {
    case mediaRemote
    case spotify
}

public struct SourceTrack: Equatable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let album: String
    public let sourceName: String
    public let duration: Double
    /// Playback position in seconds, valid at `positionTimestamp`.
    public let position: Double
    /// Epoch milliseconds.
    public let positionTimestamp: Double
    public let playbackState: PlaybackState
    public let artworkDataBase64: String?
    public let artworkMimeType: String?
    public let artworkUrl: String?

    public init(
        id: String,
        title: String,
        artist: String,
        album: String,
        sourceName: String,
        duration: Double,
        position: Double,
        positionTimestamp: Double,
        playbackState: PlaybackState,
        artworkDataBase64: String? = nil,
        artworkMimeType: String? = nil,
        artworkUrl: String? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.sourceName = sourceName
        self.duration = duration
        self.position = position
        self.positionTimestamp = positionTimestamp
        self.playbackState = playbackState
        self.artworkDataBase64 = artworkDataBase64
        self.artworkMimeType = artworkMimeType
        self.artworkUrl = artworkUrl
    }
}

public struct SourceEvent: Equatable, Sendable {
    public let source: SourceName
    public let track: SourceTrack?

    public init(source: SourceName, track: SourceTrack?) {
        self.source = source
        self.track = track
    }
}

public enum AudioStatus: Equatable, Sendable {
    case started
    case permissionDenied
    case stopped
    case error(String)

    public var bannerMessage: String {
        switch self {
        case .started, .stopped:
            return ""
        case .permissionDenied:
            return "System Audio Recording permission is required for waveform"
        case .error(let message):
            return message.isEmpty ? "Audio helper error" : message
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var fullscreen: Bool
    public var alwaysOnTop: Bool
    public var clickThrough: Bool
    public var showAlbum: Bool
    public var showNothingPlaying: Bool
    public var artworkBlur: Double
    public var artworkBrightness: Double
    public var overlayOpacity: Double
    public var waveformWidthPercent: Double
    public var waveformHeight: Double
    public var lineWidth: Double
    public var waveformColorStart: String
    public var waveformColorEnd: String
    public var waveformFillOpacity: Double
    public var waveformGlow: Double
    public var spectrumBucketCount: Double
    public var bassLevel: Double
    public var autoScaleStrength: Double
    public var autoScaleMaxGain: Double
    public var sensitivity: Double
    public var smoothing: Double
    public var idleAmplitude: Double
    public var textScale: Double

    public static let `default` = AppSettings(
        fullscreen: false,
        alwaysOnTop: false,
        clickThrough: false,
        showAlbum: false,
        showNothingPlaying: true,
        artworkBlur: 12,
        artworkBrightness: 0.7,
        overlayOpacity: 0.85,
        waveformWidthPercent: 100,
        waveformHeight: 200,
        lineWidth: 1,
        waveformColorStart: "#7dd3fc",
        waveformColorEnd: "#f0abfc",
        waveformFillOpacity: 0.8,
        waveformGlow: 44,
        spectrumBucketCount: 384,
        bassLevel: 0.6,
        autoScaleStrength: 1,
        autoScaleMaxGain: 2.2,
        sensitivity: 4,
        smoothing: 0.75,
        idleAmplitude: 0,
        textScale: 1
    )
}
