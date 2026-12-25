import MusicvisCore
import SwiftUI

struct TrackInfoView: View {
    let track: TrackInfo?
    let settings: AppSettings
    let windowWidth: CGFloat

    var body: some View {
        let scale = max(0.5, settings.textScale)
        let titleSize = min(48, max(24, windowWidth * 0.04)) * scale
        let secondarySize = min(24, max(16, windowWidth * 0.02)) * scale

        Group {
            if let track {
                VStack(spacing: secondarySize * 0.35) {
                    HStack(alignment: .firstTextBaseline, spacing: titleSize * 0.24) {
                        Image(systemName: "music.note")
                            .font(.system(size: titleSize * 0.72, weight: .medium))
                            .foregroundStyle(.white.opacity(0.78))
                        Text(track.title)
                            .font(.system(size: titleSize, weight: .semibold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }

                    HStack(spacing: secondarySize * 0.34) {
                        Image(systemName: "person")
                            .font(.system(size: secondarySize * 0.78, weight: .medium))
                            .foregroundStyle(.white.opacity(0.78))
                        Text(track.artist.isEmpty ? track.sourceName : track.artist)
                            .font(.system(size: secondarySize, weight: .regular))
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    if settings.showAlbum && !track.album.isEmpty {
                        HStack(spacing: secondarySize * 0.34) {
                            Image(systemName: "opticaldisc")
                                .font(.system(size: secondarySize * 0.78, weight: .medium))
                                .foregroundStyle(.white.opacity(0.78))
                            Text(track.album)
                                .font(.system(size: secondarySize, weight: .regular))
                                .foregroundStyle(.white.opacity(0.8))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                }
                .frame(maxWidth: min(960, windowWidth * 0.76))
                .shadow(color: .black.opacity(0.5), radius: 7, x: 0, y: 2)
            } else {
                Text("Listening to Mac audio")
                    .font(.system(size: min(24, max(16, windowWidth * 0.02)), weight: .regular))
                    .foregroundStyle(.white.opacity(0.78))
                    .shadow(color: .black.opacity(0.5), radius: 7, x: 0, y: 2)
            }
        }
    }
}
