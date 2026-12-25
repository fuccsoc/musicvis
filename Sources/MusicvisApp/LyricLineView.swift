import Foundation
import MusicvisCore
import SwiftUI

struct LyricLineView: View {
    let track: TrackInfo?
    let windowWidth: CGFloat

    var body: some View {
        let isTicking = track?.playbackState == .playing && !(track?.lyricLines.isEmpty ?? true)
        let fontSize = min(32, max(18, windowWidth * 0.024))
        let fixedHeight = fontSize * 1.25 * 2 + fontSize * 0.3

        Group {
            if isTicking {
                TimelineView(.periodic(from: .now, by: 0.08)) { timeline in
                    lyricText(at: timeline.date, fontSize: fontSize)
                }
            } else {
                lyricText(at: Date(), fontSize: fontSize)
            }
        }
        .frame(maxWidth: min(1280, windowWidth * 0.86))
        .frame(height: fixedHeight)
    }

    @ViewBuilder
    private func lyricText(at date: Date, fontSize: CGFloat) -> some View {
        let match = currentMatch(at: date)
        let lineKey = match.text.isEmpty ? "empty" : "\(track?.id ?? "none"):\(match.index)"

        ZStack {
            if !match.text.isEmpty {
                Text(match.text)
                    .id(lineKey)
                    .font(.system(size: fontSize, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.56), radius: 7, x: 0, y: 2)
                    .transition(
                        .asymmetric(
                            insertion: .opacity.combined(with: .offset(y: fontSize * 0.35)).combined(with: .scale(scale: 0.985)),
                            removal: .opacity
                        )
                    )
            }
        }
        .animation(.easeOut(duration: 0.36), value: lineKey)
    }

    private func currentMatch(at date: Date) -> LyricMatch {
        guard let track else {
            return LyricMatch(index: -1, text: "")
        }
        let nowMs = date.timeIntervalSince1970 * 1000
        let elapsed = track.playbackState == .playing ? max(0, nowMs - track.positionUpdatedAt) / 1000.0 : 0
        let rawPosition = track.position + elapsed
        let position = track.duration > 0 ? min(track.duration, rawPosition) : rawPosition
        return LyricsParser.lyricMatchAt(track.lyricLines, position: position)
    }
}
