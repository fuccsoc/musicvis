import Foundation

public struct LyricsQuery: Equatable, Hashable, Sendable {
    public let artist: String
    public let title: String
    public let album: String
    public let duration: Double

    public init(artist: String, title: String, album: String, duration: Double) {
        self.artist = artist
        self.title = title
        self.album = album
        self.duration = duration
    }
}

public typealias HTTPDataFetcher = @Sendable (URL, [String: String]) async throws -> (Data, Int)

public actor LyricsService {
    private struct CacheEntry {
        let lines: [TimedLyricLine]?
        let timestamp: TimeInterval
    }

    private struct FetchResult {
        let lines: [TimedLyricLine]?
        let transientFailure: Bool
    }

    private struct JSONResult<T> {
        let payload: T?
        let transientFailure: Bool
    }

    private struct LyricsResponse: Decodable {
        let trackName: String?
        let artistName: String?
        let albumName: String?
        let duration: Double?
        let syncedLyrics: String?
        let instrumental: Bool?
    }

    private struct NeteaseSearchResponse: Decodable {
        struct Result: Decodable {
            let songs: [NeteaseSong]?
        }
        let result: Result?
    }

    private struct NeteaseSong: Decodable {
        struct Album: Decodable {
            let name: String?
        }
        let id: Int?
        let name: String?
        let duration: Double?
        let album: Album?
    }

    private struct NeteaseLyricsResponse: Decodable {
        struct Lrc: Decodable {
            let lyric: String?
        }
        let lrc: Lrc?
    }

    private struct MusixmatchHeader: Decodable {
        let status_code: Int?
        let mode: String?
    }

    /// Decodes a nested object that Musixmatch sometimes returns as an empty string `""` or `[]` on errors.
    private struct LossyDecodable<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws {
            self.value = try? T(from: decoder)
        }
    }

    private struct MusixmatchTokenResponse: Decodable {
        struct Body: Decodable {
            let user_token: String?
        }
        struct Message: Decodable {
            let header: MusixmatchHeader?
            let body: LossyDecodable<Body>?
        }
        let message: Message?
    }

    private struct MusixmatchMacroResponse: Decodable {
        struct Track: Decodable {
            let instrumental: Bool?
            let has_subtitles: Int?
        }
        struct MatcherBody: Decodable {
            let track: Track?
        }
        struct MatcherMessage: Decodable {
            let header: MusixmatchHeader?
            let body: LossyDecodable<MatcherBody>?
        }
        struct MatcherWrapper: Decodable {
            let message: MatcherMessage?
        }
        struct Subtitle: Decodable {
            let subtitle_body: String?
        }
        struct SubtitleItem: Decodable {
            let subtitle: Subtitle?
        }
        struct SubtitlesBody: Decodable {
            let subtitle_list: [SubtitleItem]?
        }
        struct SubtitlesMessage: Decodable {
            let body: LossyDecodable<SubtitlesBody>?
        }
        struct SubtitlesWrapper: Decodable {
            let message: SubtitlesMessage?
        }
        struct LyricsFlags: Decodable {
            let restricted: Bool?
        }
        struct LyricsBody: Decodable {
            let lyrics: LyricsFlags?
        }
        struct LyricsMessage: Decodable {
            let body: LossyDecodable<LyricsBody>?
        }
        struct LyricsWrapper: Decodable {
            let message: LyricsMessage?
        }
        struct MacroCalls: Decodable {
            let matcherTrack: MatcherWrapper?
            let trackSubtitles: SubtitlesWrapper?
            let trackLyrics: LyricsWrapper?

            enum CodingKeys: String, CodingKey {
                case matcherTrack = "matcher.track.get"
                case trackSubtitles = "track.subtitles.get"
                case trackLyrics = "track.lyrics.get"
            }
        }
        struct Body: Decodable {
            let macro_calls: MacroCalls?
        }
        struct Message: Decodable {
            let body: LossyDecodable<Body>?
        }
        let message: Message?
    }

    private static let maxCacheEntries = 300
    private static let missTTL: TimeInterval = 5 * 60
    private static let refreshInterval: TimeInterval = 10
    private static let requestTimeout: TimeInterval = 8

    private static let lrclibHeaders = [
        "User-Agent": "musicvis (https://github.com/fuccsoc/musicvis)"
    ]
    private static let neteaseBaseURL = "https://music.xianqiao.wang/neteaseapiv2"
    private static let neteaseHeaders = [
        "User-Agent": "Mozilla/5.0 musicvis"
    ]
    private static let musixmatchBaseURL = "https://apic-appmobile.musixmatch.com/ws/1.1"
    private static let musixmatchHeaders = [
        "Accept": "application/json",
        "Accept-Language": "en-US,en;q=0.9",
        "X-Cookie": "x-mxm-token-guid=",
        "X-User-Agent": "Musixmatch/2025120901 CFNetwork/3860.300.31 Darwin/25.2.0",
        "x-mxm-app-version": "10.1.1"
    ]

    private let fetcher: HTTPDataFetcher
    private let onLyricsResolved: (@Sendable (LyricsQuery, [TimedLyricLine]) -> Void)?
    private var cache: [String: CacheEntry] = [:]
    private var cacheOrder: [String] = []
    private var inFlight: [String: Task<FetchResult, Never>] = [:]
    private var refreshStartedAt: [String: TimeInterval] = [:]
    private var musixmatchToken: String?
    private var musixmatchTokenTask: Task<String?, Never>?
    private var musixmatchTokenRetryAfter: TimeInterval = 0

    public init(
        fetcher: HTTPDataFetcher? = nil,
        onLyricsResolved: (@Sendable (LyricsQuery, [TimedLyricLine]) -> Void)? = nil
    ) {
        self.fetcher = fetcher ?? Self.defaultFetcher
        self.onLyricsResolved = onLyricsResolved
    }

    private static let sharedSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = requestTimeout
        return URLSession(configuration: config)
    }()

    private static let defaultFetcher: HTTPDataFetcher = { url, headers in
        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let (data, response) = try await sharedSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (data, status)
    }

    private func cacheKey(for query: LyricsQuery) -> String {
        [
            LyricsParser.cleanText(query.artist),
            LyricsParser.cleanText(query.title),
            LyricsParser.cleanText(query.album),
            String(Int(query.duration.rounded()))
        ].joined(separator: "::")
    }

    /// Returns cached lyrics immediately without touching the network.
    public func cachedLyrics(for query: LyricsQuery) -> [TimedLyricLine] {
        cache[cacheKey(for: query)]?.lines ?? []
    }

    /// Starts a throttled background lookup so cached lyrics are populated asynchronously.
    public func refreshLyrics(for query: LyricsQuery) {
        let key = cacheKey(for: query)
        let now = Date().timeIntervalSinceReferenceDate
        if now - (refreshStartedAt[key] ?? -.infinity) < Self.refreshInterval {
            return
        }
        refreshStartedAt[key] = now
        Task {
            await self.resolveLyrics(query)
        }
    }

    /// Resolves lyrics directly (useful in tests or awaited workflows).
    public func resolveLyrics(_ query: LyricsQuery) async {
        let key = cacheKey(for: query)
        let now = Date().timeIntervalSinceReferenceDate
        if let existing = cache[key], existing.lines != nil || now - existing.timestamp <= Self.missTTL {
            return
        }

        let task: Task<FetchResult, Never>
        if let existing = inFlight[key] {
            task = existing
        } else {
            MusicvisLogger.debug("lyrics", cache[key] != nil ? "cache retry key=\"\(key)\"" : "cache miss key=\"\(key)\"")
            task = Task {
                await self.fetchLyrics(query)
            }
            inFlight[key] = task
        }

        let result = await task.value
        inFlight.removeValue(forKey: key)

        if result.lines == nil && result.transientFailure {
            MusicvisLogger.debug("lyrics", "lookup transient failure key=\"\(key)\"")
            return
        }

        let isFirstResult = cache[key] == nil
        storeLyrics(key: key, lines: result.lines)

        if let lines = result.lines, !lines.isEmpty {
            onLyricsResolved?(query, lines)
        }

        if !MusicvisLogger.isLyricsOnlyDebug && isFirstResult {
            let label = [LyricsParser.cleanText(query.artist), LyricsParser.cleanText(query.title)]
                .filter { !$0.isEmpty }
                .joined(separator: " - ")
            if let lines = result.lines {
                MusicvisLogger.log("info", "Lyrics found for \(label): \(lines.count) synced lines")
            } else {
                MusicvisLogger.log("info", "No synced lyrics found for \(label)")
            }
        }
    }

    private func storeLyrics(key: String, lines: [TimedLyricLine]?) {
        cache[key] = CacheEntry(lines: lines, timestamp: Date().timeIntervalSinceReferenceDate)
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        while cacheOrder.count > Self.maxCacheEntries {
            let oldest = cacheOrder.removeFirst()
            cache.removeValue(forKey: oldest)
            refreshStartedAt.removeValue(forKey: oldest)
        }
    }

    private func isTransientStatus(_ status: Int?) -> Bool {
        guard let status else { return true }
        return status == 429 || status >= 500
    }

    private func makeURL(_ base: String, queryItems: [(String, String)]) -> URL? {
        var components = URLComponents(string: base)
        components?.queryItems = queryItems.map { URLQueryItem(name: $0.0, value: $0.1) }
        return components?.url
    }

    private func fetchJSON<T: Decodable>(_ url: URL, headers: [String: String], label: String) async -> JSONResult<T> {
        let data: Data
        let status: Int
        do {
            (data, status) = try await fetcher(url, headers)
        } catch {
            MusicvisLogger.debug("lyrics", "\(label) failed error=\"\(error.localizedDescription)\"")
            return JSONResult(payload: nil, transientFailure: true)
        }
        guard (200..<300).contains(status) else {
            MusicvisLogger.debug("lyrics", "\(label) failed http=\(status)")
            return JSONResult(payload: nil, transientFailure: isTransientStatus(status))
        }
        do {
            let decoded = try JSONDecoder().decode(T.self, from: data)
            return JSONResult(payload: decoded, transientFailure: false)
        } catch {
            MusicvisLogger.debug("lyrics", "\(label) json failed error=\"\(error.localizedDescription)\"")
            return JSONResult(payload: nil, transientFailure: true)
        }
    }

    private func firstResult(_ providers: [@Sendable () async -> FetchResult]) async -> FetchResult {
        guard !providers.isEmpty else {
            return FetchResult(lines: nil, transientFailure: false)
        }
        return await withTaskGroup(of: FetchResult.self) { group in
            for provider in providers {
                group.addTask {
                    await provider()
                }
            }
            var transientFailure = false
            for await result in group {
                transientFailure = transientFailure || result.transientFailure
                if result.lines != nil {
                    group.cancelAll()
                    return result
                }
            }
            return FetchResult(lines: nil, transientFailure: transientFailure)
        }
    }

    private func fetchLyrics(_ query: LyricsQuery) async -> FetchResult {
        await firstResult([
            { await self.fetchLrclibLyrics(query) },
            { await self.fetchNeteaseLyrics(query) },
            { await self.fetchMusixmatchLyrics(query) }
        ])
    }

    private func lyricCandidates(for query: LyricsQuery) -> [(artist: String, title: String, album: String)] {
        let artist = LyricsParser.cleanText(query.artist)
        let title = LyricsParser.cleanText(query.title)
        let album = LyricsParser.cleanText(query.album)
        var candidates: [(artist: String, title: String, album: String)] = []
        var seen = Set<String>()

        func appendIfValid(artist: String, title: String, album: String) {
            guard !artist.isEmpty, !title.isEmpty else { return }
            let key = "\(artist)::\(title)::\(album)"
            if seen.insert(key).inserted {
                candidates.append((artist, title, album))
            }
        }

        appendIfValid(artist: artist, title: title, album: album)
        if let split = LyricsParser.splitTitleArtist(title) {
            appendIfValid(artist: split.artist, title: split.title, album: album)
        }
        return candidates
    }

    private func parseLrclibPayload(_ payload: LyricsResponse?) -> [TimedLyricLine]? {
        guard let payload, let synced = payload.syncedLyrics, !synced.isEmpty, payload.instrumental != true else {
            return nil
        }
        let lines = LyricsParser.parseSyncedLyrics(synced)
        return lines.isEmpty ? nil : lines
    }

    private func fetchExactLrclib(
        query: LyricsQuery,
        candidate: (artist: String, title: String, album: String)
    ) async -> FetchResult {
        var baseParams: [(String, String)] = [
            ("track_name", candidate.title),
            ("artist_name", candidate.artist)
        ]
        if !candidate.album.isEmpty {
            baseParams.append(("album_name", candidate.album))
        }

        var attempts = [baseParams]
        if query.duration > 0 {
            var withDuration = baseParams
            withDuration.append(("duration", String(Int(query.duration.rounded()))))
            attempts.insert(withDuration, at: 0)
        }

        var transientFailure = false
        for params in attempts {
            guard let url = makeURL("https://lrclib.net/api/get", queryItems: params) else { continue }
            MusicvisLogger.debug("lyrics", "lrclib exact request url=\"\(url.absoluteString)\"")
            let result: JSONResult<LyricsResponse> = await fetchJSON(url, headers: Self.lrclibHeaders, label: "lrclib exact")
            transientFailure = transientFailure || result.transientFailure
            if let lines = parseLrclibPayload(result.payload) {
                MusicvisLogger.debug("lyrics", "lrclib exact hit lines=\(lines.count)")
                return FetchResult(lines: lines, transientFailure: false)
            }
        }

        return FetchResult(lines: nil, transientFailure: transientFailure)
    }

    private func chooseLrclibSearchResult(
        query: LyricsQuery,
        candidate: (artist: String, title: String, album: String),
        items: [LyricsResponse]
    ) -> [TimedLyricLine]? {
        let expectedTitle = LyricsParser.stripProviderTitleNoise(candidate.title)
        struct Scored {
            let lines: [TimedLyricLine]
            let titleMatches: Bool
            let durationDiff: Double?
        }

        let scored: [Scored] = items.compactMap { item in
            guard let lines = parseLrclibPayload(item) else { return nil }
            let titleMatches = !expectedTitle.isEmpty
                && LyricsParser.stripProviderTitleNoise(item.trackName ?? "") == expectedTitle
            let durationDiff: Double? = if query.duration > 0, let d = item.duration, d.isFinite {
                abs(d - query.duration)
            } else {
                nil
            }
            if let durationDiff, durationDiff > 8 {
                return nil
            }
            return Scored(lines: lines, titleMatches: titleMatches, durationDiff: durationDiff)
        }

        guard !scored.isEmpty else { return nil }
        let sorted = scored.sorted { a, b in
            if a.titleMatches != b.titleMatches {
                return a.titleMatches
            }
            if let da = a.durationDiff, let db = b.durationDiff {
                return da < db
            }
            return false
        }
        return sorted[0].lines
    }

    private func fetchSearchLrclib(
        query: LyricsQuery,
        candidate: (artist: String, title: String, album: String)
    ) async -> FetchResult {
        let q = [candidate.artist, candidate.title, candidate.album]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let attempts: [[(String, String)]] = [
            [("track_name", candidate.title), ("artist_name", candidate.artist)],
            [("q", q)]
        ]

        var transientFailure = false
        for params in attempts {
            guard let url = makeURL("https://lrclib.net/api/search", queryItems: params) else { continue }
            MusicvisLogger.debug("lyrics", "lrclib search request url=\"\(url.absoluteString)\"")
            let result: JSONResult<[LyricsResponse]> = await fetchJSON(url, headers: Self.lrclibHeaders, label: "lrclib search")
            transientFailure = transientFailure || result.transientFailure
            if let lines = chooseLrclibSearchResult(query: query, candidate: candidate, items: result.payload ?? []) {
                MusicvisLogger.debug("lyrics", "lrclib search hit lines=\(lines.count)")
                return FetchResult(lines: lines, transientFailure: false)
            }
        }
        return FetchResult(lines: nil, transientFailure: transientFailure)
    }

    private func fetchLrclibLyrics(_ query: LyricsQuery) async -> FetchResult {
        let candidates = lyricCandidates(for: query)
        return await firstResult(
            candidates.map { candidate in
                {
                    let exact = await self.fetchExactLrclib(query: query, candidate: candidate)
                    if exact.lines != nil {
                        return exact
                    }
                    let searched = await self.fetchSearchLrclib(query: query, candidate: candidate)
                    return FetchResult(
                        lines: searched.lines,
                        transientFailure: exact.transientFailure || searched.transientFailure
                    )
                }
            }
        )
    }

    private func chooseNeteaseSong(query: LyricsQuery, songs: [NeteaseSong]) -> NeteaseSong? {
        let album = LyricsParser.normalizeProviderText(query.album)
        let title = LyricsParser.stripProviderTitleNoise(query.title)
        let durationMs = query.duration > 0 ? query.duration * 1000 : 0
        guard !title.isEmpty else { return nil }

        let titleMatches = songs.filter {
            LyricsParser.stripProviderTitleNoise($0.name ?? "") == title
        }
        guard !titleMatches.isEmpty else { return nil }

        if !album.isEmpty,
           let match = titleMatches.first(where: { LyricsParser.normalizeProviderText($0.album?.name ?? "") == album }) {
            return match
        }
        if durationMs > 0,
           let match = titleMatches.first(where: { abs(durationMs - ($0.duration ?? 0)) < 3000 }) {
            return match
        }
        return titleMatches.first
    }

    private func fetchNeteaseLyrics(_ query: LyricsQuery) async -> FetchResult {
        let title = LyricsParser.stripProviderTitleNoise(query.title)
        let search = [title, LyricsParser.cleanText(query.artist)]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !search.isEmpty else {
            return FetchResult(lines: nil, transientFailure: false)
        }

        guard let searchURL = makeURL(
            "\(Self.neteaseBaseURL)/search",
            queryItems: [("limit", "10"), ("type", "1"), ("keywords", search)]
        ) else {
            return FetchResult(lines: nil, transientFailure: false)
        }
        MusicvisLogger.debug("lyrics", "netease search request")
        let searched: JSONResult<NeteaseSearchResponse> = await fetchJSON(
            searchURL,
            headers: Self.neteaseHeaders,
            label: "netease search"
        )
        guard let searchPayload = searched.payload else {
            return FetchResult(lines: nil, transientFailure: searched.transientFailure)
        }

        let songs = searchPayload.result?.songs ?? []
        guard let song = chooseNeteaseSong(query: query, songs: songs), let songID = song.id else {
            MusicvisLogger.debug("lyrics", "netease search no-match results=\(songs.count)")
            return FetchResult(lines: nil, transientFailure: false)
        }

        guard let lyricURL = makeURL(
            "\(Self.neteaseBaseURL)/lyric",
            queryItems: [("id", String(songID))]
        ) else {
            return FetchResult(lines: nil, transientFailure: false)
        }
        MusicvisLogger.debug("lyrics", "netease lyric request id=\(songID)")
        let lyric: JSONResult<NeteaseLyricsResponse> = await fetchJSON(
            lyricURL,
            headers: Self.neteaseHeaders,
            label: "netease lyric"
        )
        guard let lyricPayload = lyric.payload else {
            return FetchResult(lines: nil, transientFailure: lyric.transientFailure)
        }

        let lines = LyricsParser.filterLyricCredits(LyricsParser.parseSyncedLyrics(lyricPayload.lrc?.lyric ?? ""))
        guard !lines.isEmpty else {
            MusicvisLogger.debug("lyrics", "netease lyric empty")
            return FetchResult(lines: nil, transientFailure: false)
        }
        MusicvisLogger.debug("lyrics", "netease hit lines=\(lines.count)")
        return FetchResult(lines: lines, transientFailure: false)
    }

    private func requestMusixmatchToken() async -> String? {
        MusicvisLogger.debug("lyrics", "musixmatch token request")
        guard let url = makeURL("\(Self.musixmatchBaseURL)/token.get", queryItems: [("app_id", "mac-ios-v2.0")]) else {
            return nil
        }
        let result: JSONResult<MusixmatchTokenResponse> = await fetchJSON(
            url,
            headers: Self.musixmatchHeaders,
            label: "musixmatch token"
        )
        let now = Date().timeIntervalSinceReferenceDate
        guard let payload = result.payload else {
            musixmatchTokenRetryAfter = now + (result.transientFailure ? 30 : 120)
            return nil
        }
        let status = payload.message?.header?.status_code ?? 0
        let token = payload.message?.body?.value?.user_token
        guard status == 200, let token, !token.isEmpty else {
            MusicvisLogger.debug("lyrics", "musixmatch token rejected status=\(status)")
            musixmatchTokenRetryAfter = now + ((isTransientStatus(status) || status == 401) ? 120 : 300)
            return nil
        }
        MusicvisLogger.debug("lyrics", "musixmatch token ok")
        musixmatchToken = token
        musixmatchTokenRetryAfter = 0
        return token
    }

    private func getMusixmatchToken() async -> String? {
        if let token = musixmatchToken {
            return token
        }
        if Date().timeIntervalSinceReferenceDate < musixmatchTokenRetryAfter {
            MusicvisLogger.debug("lyrics", "musixmatch token skip reason=backoff")
            return nil
        }
        if let existing = musixmatchTokenTask {
            return await existing.value
        }
        let task = Task<String?, Never> {
            await self.requestMusixmatchToken()
        }
        musixmatchTokenTask = task
        let token = await task.value
        musixmatchTokenTask = nil
        return token
    }

    private func fetchMusixmatchLyrics(_ query: LyricsQuery) async -> FetchResult {
        guard let token = await getMusixmatchToken() else {
            return FetchResult(lines: nil, transientFailure: true)
        }

        let duration = max(0, Int(floor(query.duration)))
        let params: [(String, String)] = [
            ("format", "json"),
            ("namespace", "lyrics_richsynched"),
            ("subtitle_format", "mxm"),
            ("app_id", "mac-ios-v2.0"),
            ("q_album", LyricsParser.cleanText(query.album)),
            ("q_artist", LyricsParser.cleanText(query.artist)),
            ("q_artists", LyricsParser.cleanText(query.artist)),
            ("q_track", LyricsParser.cleanText(query.title)),
            ("q_duration", String(duration)),
            ("f_subtitle_length", String(duration)),
            ("usertoken", token),
            ("part", "track_structure,track_performer_tagging")
        ]
        guard let url = makeURL("\(Self.musixmatchBaseURL)/macro.subtitles.get", queryItems: params) else {
            return FetchResult(lines: nil, transientFailure: false)
        }

        MusicvisLogger.debug("lyrics", "musixmatch macro request")
        let result: JSONResult<MusixmatchMacroResponse> = await fetchJSON(
            url,
            headers: Self.musixmatchHeaders,
            label: "musixmatch macro"
        )
        guard let payload = result.payload else {
            return FetchResult(lines: nil, transientFailure: result.transientFailure)
        }

        let calls = payload.message?.body?.value?.macro_calls
        let matcher = calls?.matcherTrack?.message
        let matcherStatus = matcher?.header?.status_code ?? 0
        if matcherStatus != 200 {
            MusicvisLogger.debug("lyrics", "musixmatch matcher rejected status=\(matcherStatus) mode=\"\(matcher?.header?.mode ?? "")\"")
            if matcherStatus == 401 {
                musixmatchToken = nil
                musixmatchTokenRetryAfter = Date().timeIntervalSinceReferenceDate + 120
            }
            let transient = matcherStatus == 401 || matcherStatus == 402 || matcherStatus == 429 || matcherStatus >= 500
            return FetchResult(lines: nil, transientFailure: transient)
        }

        if calls?.trackLyrics?.message?.body?.value?.lyrics?.restricted == true {
            MusicvisLogger.debug("lyrics", "musixmatch restricted")
            return FetchResult(lines: nil, transientFailure: false)
        }

        let track = matcher?.body?.value?.track
        if track?.instrumental == true {
            return FetchResult(lines: nil, transientFailure: false)
        }
        if (track?.has_subtitles ?? 0) == 0 {
            MusicvisLogger.debug("lyrics", "musixmatch no-subtitles")
            return FetchResult(lines: nil, transientFailure: false)
        }

        let subtitleBody = calls?.trackSubtitles?.message?.body?.value?.subtitle_list?.first?.subtitle?.subtitle_body ?? ""
        let lines = LyricsParser.parseMusixmatchSubtitleBody(subtitleBody)
        guard !lines.isEmpty else {
            MusicvisLogger.debug("lyrics", "musixmatch subtitle empty")
            return FetchResult(lines: nil, transientFailure: false)
        }

        MusicvisLogger.debug("lyrics", "musixmatch hit lines=\(lines.count)")
        return FetchResult(lines: lines, transientFailure: false)
    }
}
