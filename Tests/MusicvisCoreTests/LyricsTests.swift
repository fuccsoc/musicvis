import Foundation
import Testing
@testable import MusicvisCore

@Suite("Lyrics")
struct LyricsTests {
    @Test func parsesSyncedLyricTimestamps() {
        let lines = LyricsParser.parseSyncedLyrics("[00:01.20]First line\n[00:04.50][00:05.00]Second line")

        #expect(
            lines == [
                TimedLyricLine(time: 1.2, text: "First line"),
                TimedLyricLine(time: 4.5, text: "Second line"),
                TimedLyricLine(time: 5.0, text: "Second line")
            ]
        )
    }

    @Test func returnsActiveLyricLineForPlaybackPosition() {
        let lines = LyricsParser.parseSyncedLyrics("[00:01.00]First\n[00:04.00]Second")

        #expect(LyricsParser.lyricLineAt(lines, position: 0) == "")
        #expect(LyricsParser.lyricLineAt(lines, position: 1.1) == "First")
        #expect(LyricsParser.lyricLineAt(lines, position: 4.2) == "Second")
    }

    @Test func parsesMusixmatchJSONSubtitleBodies() {
        let raw = """
        [
          {"text":"First","time":{"total":1.3}},
          {"text":"Second","time":{"total":2.8}}
        ]
        """
        let lines = LyricsParser.parseMusixmatchSubtitleBody(raw)

        #expect(
            lines == [
                TimedLyricLine(time: 1.3, text: "First"),
                TimedLyricLine(time: 2.8, text: "Second")
            ]
        )
    }

    @Test func parsesMusixmatchLRCSubtitleBodies() {
        #expect(
            LyricsParser.parseMusixmatchSubtitleBody("[00:03.00]Line") == [TimedLyricLine(time: 3.0, text: "Line")]
        )
    }

    @Test func fillsCacheFromBackgroundRefresh() async {
        let service = LyricsService(fetcher: { url, _ in
            if url.absoluteString.hasPrefix("https://lrclib.net/api/get") {
                let data = #"{"syncedLyrics":"[00:01.00]Hello\n[00:03.00]World"}"#.data(using: .utf8)!
                return (data, 200)
            }
            return (Data("{}".utf8), 404)
        })
        let query = LyricsQuery(artist: "Cache Artist", title: "Cache Song", album: "", duration: 120)

        let before = await service.cachedLyrics(for: query)
        #expect(before.isEmpty)

        await service.resolveLyrics(query)

        let cached = await service.cachedLyrics(for: query)
        #expect(cached.count == 2)
        #expect(LyricsParser.lyricLineAt(cached, position: 3.2) == "World")
    }

    @Test func doesNotCacheTransientProviderFailures() async {
        let service = LyricsService(fetcher: { _, _ in
            (Data(), 503)
        })
        let query = LyricsQuery(artist: "Flaky Artist", title: "Flaky Song", album: "", duration: 100)

        await service.resolveLyrics(query)
        let cached = await service.cachedLyrics(for: query)
        #expect(cached.isEmpty)
    }

    @Test func ignoresUnrelatedNeteaseSearchResultsEvenIfDurationMatches() async {
        let service = LyricsService(fetcher: { url, _ in
            if url.absoluteString.hasPrefix("https://music.xianqiao.wang/neteaseapiv2/search") {
                let json = """
                {"result":{"songs":[{"id":999,"name":"青花瓷","duration":200000,"album":{"name":"Wrong Album"}}]}}
                """
                return (Data(json.utf8), 200)
            }
            if url.absoluteString.hasPrefix("https://music.xianqiao.wang/neteaseapiv2/lyric") {
                let json = #"{"lrc":{"lyric":"[00:01.00]Wrong Chinese Lyric"}}"#
                return (Data(json.utf8), 200)
            }
            return (Data("{}".utf8), 404)
        })
        let query = LyricsQuery(artist: "2hollis", title: "Random Song Without Lyrics", album: "2", duration: 200)

        await service.resolveLyrics(query)
        let cached = await service.cachedLyrics(for: query)
        #expect(cached.isEmpty)
    }
}
