import MusicvisCore
import SwiftUI

struct ContentView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        GeometryReader { proxy in
            let verticalPadding = min(48, max(20, proxy.size.height * 0.04))
            let horizontalPadding = min(48, max(16, proxy.size.width * 0.04))
            let stackGap = min(24, max(14, proxy.size.height * 0.024))

            ZStack {
                BackgroundArtworkView(artworkImage: model.artworkImage, settings: model.settings)

                VStack(spacing: stackGap) {
                    WaveformView(
                        audioBuffer: model.audioService.sampleBuffer,
                        settings: model.settings,
                        containerSize: proxy.size
                    )
                    .zIndex(0)

                    LyricLineView(track: model.track, windowWidth: proxy.size.width)
                        .zIndex(1)

                    if model.track != nil || model.settings.showNothingPlaying {
                        TrackInfoView(
                            track: model.track,
                            settings: model.settings,
                            windowWidth: proxy.size.width
                        )
                        .zIndex(1)
                    }

                    let statusText = model.audioStatus?.bannerMessage ?? ""
                    if !statusText.isEmpty {
                        Text(statusText)
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.9))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: min(720, proxy.size.width * 0.76))
                            .shadow(color: .black.opacity(0.6), radius: 5, x: 0, y: 2)
                            .zIndex(1)
                    }
                }
                .padding(.vertical, verticalPadding)
                .padding(.horizontal, horizontalPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if model.isSettingsOpen {
                    HStack {
                        Spacer()
                        SettingsPanelView(model: model)
                            .padding(20)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.opacity)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .background(Color.black)
        }
        .ignoresSafeArea()
    }
}
