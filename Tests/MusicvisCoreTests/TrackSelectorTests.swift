import Testing
@testable import MusicvisCore

@Suite("Track selector")
struct TrackSelectorTests {
    private let spotifyPaused = SourceTrack(
        id: "spotify:track:1",
        title: "Song \"雪\"\nTwo",
        artist: "Artist",
        album: "Album",
        sourceName: "Spotify",
        duration: 206,
        position: 25.44,
        positionTimestamp: 1000,
        playbackState: .paused
    )

    @Test func overridesStaleSystemSpotifyEvenWhenPaused() {
        let staleSystemSpotify = SourceTrack(
            id: "spotify:track:old",
            title: "Old song",
            artist: "Artist",
            album: "Album",
            sourceName: "Spotify",
            duration: 206,
            position: 10,
            positionTimestamp: 900,
            playbackState: .playing
        )

        #expect(TrackSelector.selectTrack(spotify: spotifyPaused, system: staleSystemSpotify) == spotifyPaused)
        #expect(TrackSelector.selectTrack(spotify: spotifyPaused, system: nil) == spotifyPaused)
    }

    @Test func letsAnotherSystemPlayerTakeOverWhenSpotifyIsPaused() {
        let otherPlayer = SourceTrack(
            id: "music:1",
            title: "Other",
            artist: "Artist",
            album: "Album",
            sourceName: "Music",
            duration: 180,
            position: 12,
            positionTimestamp: 1000,
            playbackState: .playing
        )
        let spotifyPlaying = SourceTrack(
            id: spotifyPaused.id,
            title: spotifyPaused.title,
            artist: spotifyPaused.artist,
            album: spotifyPaused.album,
            sourceName: "Spotify",
            duration: spotifyPaused.duration,
            position: spotifyPaused.position,
            positionTimestamp: spotifyPaused.positionTimestamp,
            playbackState: .playing
        )

        #expect(TrackSelector.selectTrack(spotify: spotifyPaused, system: otherPlayer) == otherPlayer)
        #expect(TrackSelector.selectTrack(spotify: spotifyPlaying, system: otherPlayer)?.sourceName == "Spotify")
        #expect(TrackSelector.selectTrack(spotify: nil, system: otherPlayer) == otherPlayer)
    }
}
