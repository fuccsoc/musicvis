import Foundation

public enum TrackSelector {
    /// Picks the active track between direct Spotify metadata and system MediaRemote.
    /// A playing Spotify always wins; a paused Spotify overrides a stale Spotify
    /// MediaRemote session, while another active system player takes over.
    public static func selectTrack(spotify: SourceTrack?, system: SourceTrack?) -> SourceTrack? {
        guard let spotify else {
            return system
        }
        if spotify.playbackState == .playing {
            return spotify
        }
        if let system, system.sourceName.range(of: "spotify", options: .caseInsensitive) == nil {
            return system
        }
        return spotify
    }
}
