import Foundation

public enum LyricsParser {
    /// Show a line slightly before its timestamp so it lands with the vocal.
    public static let lyricLeadSeconds: Double = 0.16

    public static func lyricMatchAt(_ lines: [TimedLyricLine]?, position: Double) -> LyricMatch {
        guard let lines, !lines.isEmpty, position >= 0 else {
            return LyricMatch(index: -1, text: "")
        }

        var low = 0
        var high = lines.count - 1
        var activeIndex = -1
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].time <= position + lyricLeadSeconds {
                activeIndex = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        if activeIndex >= 0 {
            return LyricMatch(index: activeIndex, text: lines[activeIndex].text)
        }
        return LyricMatch(index: -1, text: "")
    }

    public static func lyricLineAt(_ lines: [TimedLyricLine]?, position: Double) -> String {
        lyricMatchAt(lines, position: position).text
    }

    private static let timestampRegex = try! NSRegularExpression(
        pattern: #"\[(\d{1,2}:\d{2}(?::\d{2})?(?:\.\d{1,3})?)\]"#
    )
    private static let anyBracketTagRegex = try! NSRegularExpression(pattern: #"\[[^\]]+\]"#)
    private static let parenNoiseRegex = try! NSRegularExpression(
        pattern: #"\s*\([^)]*(official|audio|video|lyrics|remaster|remastered)[^)]*\)"#,
        options: [.caseInsensitive]
    )
    private static let bracketNoiseRegex = try! NSRegularExpression(
        pattern: #"\s*\[[^\]]*(official|audio|video|lyrics|remaster|remastered)[^\]]*\]"#,
        options: [.caseInsensitive]
    )
    private static let whitespaceRegex = try! NSRegularExpression(pattern: #"\s+"#)
    private static let dashSlashRegex = try! NSRegularExpression(pattern: #"[-/]+"#)
    private static let featNoiseRegex = try! NSRegularExpression(
        pattern: #"\s+(feat|ft|with|prod)\.?\s+.*$"#,
        options: [.caseInsensitive]
    )
    private static let trailingDashNoiseRegex = try! NSRegularExpression(pattern: #"\s*[-–—]\s+.*$"#)
    private static let splitTitleArtistRegex = try! NSRegularExpression(pattern: #"^(.+?)\s[-–—]\s(.+)$"#)
    private static let creditRegex = try! NSRegularExpression(
        pattern: #"^(作?词|作?曲|编曲|监制|制作|出品|发行|后期|混音|lrc|publish|vocal|guitar|program|produce|write|mix)\s*[:：]"#,
        options: [.caseInsensitive]
    )

    private static func replacing(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    public static func cleanText(_ value: String) -> String {
        var s = replacing(parenNoiseRegex, in: value, with: " ")
        s = replacing(bracketNoiseRegex, in: s, with: " ")
        s = replacing(whitespaceRegex, in: s, with: " ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func normalizeProviderText(_ value: String) -> String {
        var s = cleanText(value)
        s = s.replacingOccurrences(of: "（", with: "(")
            .replacingOccurrences(of: "）", with: ")")
            .replacingOccurrences(of: "【", with: "[")
            .replacingOccurrences(of: "】", with: "]")
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "′", with: "'")
            .replacingOccurrences(of: "＇", with: "'")
            .replacingOccurrences(of: "“", with: "\"")
            .replacingOccurrences(of: "”", with: "\"")
        s = replacing(dashSlashRegex, in: s, with: " ")
        s = replacing(whitespaceRegex, in: s, with: " ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func stripProviderTitleNoise(_ value: String) -> String {
        var s = normalizeProviderText(value)
        s = replacing(featNoiseRegex, in: s, with: "")
        s = replacing(trailingDashNoiseRegex, in: s, with: "")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func splitTitleArtist(_ title: String) -> (artist: String, title: String)? {
        let range = NSRange(title.startIndex..<title.endIndex, in: title)
        guard let match = splitTitleArtistRegex.firstMatch(in: title, options: [], range: range),
              let artistRange = Range(match.range(at: 1), in: title),
              let titleRange = Range(match.range(at: 2), in: title) else {
            return nil
        }
        return (cleanText(String(title[artistRange])), cleanText(String(title[titleRange])))
    }

    private static func parseTimestamp(_ raw: String) -> Double? {
        let parts = raw.split(separator: ":").compactMap { Double($0) }
        if parts.count == 2 {
            return parts[0] * 60 + parts[1]
        }
        if parts.count == 3 {
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        }
        return nil
    }

    public static func parseSyncedLyrics(_ raw: String) -> [TimedLyricLine] {
        var lines = [TimedLyricLine]()
        for rawLine in raw.components(separatedBy: .newlines) {
            let nsRange = NSRange(rawLine.startIndex..<rawLine.endIndex, in: rawLine)
            let matches = timestampRegex.matches(in: rawLine, options: [], range: nsRange)
            if matches.isEmpty {
                continue
            }
            let text = replacing(anyBracketTagRegex, in: rawLine, with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            for match in matches {
                if let timeRange = Range(match.range(at: 1), in: rawLine),
                   let time = parseTimestamp(String(rawLine[timeRange])) {
                    lines.append(TimedLyricLine(time: time, text: text))
                }
            }
        }
        return lines.sorted { $0.time < $1.time }
    }

    public static func parseMusixmatchSubtitleBody(_ raw: String) -> [TimedLyricLine] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return []
        }

        if trimmed.hasPrefix("[") || trimmed.hasPrefix("{") {
            if let data = trimmed.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) {
                let items: [[String: Any]]
                if let array = json as? [[String: Any]] {
                    items = array
                } else if let object = json as? [String: Any], let body = object["body"] as? [[String: Any]] {
                    items = body
                } else {
                    items = []
                }

                var parsed = [TimedLyricLine]()
                for item in items {
                    let timeObj = item["time"] as? [String: Any]
                    let timeVal = (timeObj?["total"] as? NSNumber)?.doubleValue
                        ?? (item["ts"] as? NSNumber)?.doubleValue
                    let text = (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if let timeVal, timeVal.isFinite, !text.isEmpty {
                        parsed.append(TimedLyricLine(time: timeVal, text: text))
                    }
                }
                if !parsed.isEmpty {
                    return parsed.sorted { $0.time < $1.time }
                }
            } else {
                MusicvisLogger.debug("lyrics", "musixmatch subtitle json parse failed")
            }
        }

        return parseSyncedLyrics(trimmed)
    }

    public static func filterLyricCredits(_ lines: [TimedLyricLine]) -> [TimedLyricLine] {
        lines.filter { line in
            guard !line.text.isEmpty, line.text != "纯音乐, 请欣赏" else {
                return false
            }
            let range = NSRange(line.text.startIndex..<line.text.endIndex, in: line.text)
            return creditRegex.firstMatch(in: line.text, options: [], range: range) == nil
        }
    }
}
