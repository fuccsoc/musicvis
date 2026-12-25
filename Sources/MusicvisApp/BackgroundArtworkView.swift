import AppKit
import MusicvisCore
import SwiftUI

struct BackgroundArtworkView: View {
    let artworkImage: NSImage?
    let settings: AppSettings

    var body: some View {
        GeometryReader { proxy in
            let bleed = settings.artworkBlur + 16
            ZStack {
                Color.black

                if let image = artworkImage {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width + bleed * 2, height: proxy.size.height + bleed * 2)
                        .blur(radius: settings.artworkBlur)
                        .opacity(max(0.15, min(1.0, settings.artworkBrightness)))
                        .clipped()
                        .transition(.opacity)
                        .animation(.easeInOut(duration: 0.5), value: artworkImage)
                } else {
                    fallbackBackdrop(size: proxy.size)
                }

                // Vertical dark gradient + subtle vignette matching CSS background-overlay.
                ZStack {
                    LinearGradient(
                        colors: [
                            Color.black.opacity(0.25),
                            Color.black.opacity(0.76)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    RadialGradient(
                        colors: [
                            Color.clear,
                            Color.black.opacity(0.38)
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: max(proxy.size.width, proxy.size.height) * 0.68
                    )
                }
                .opacity(settings.overlayOpacity)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .drawingGroup()
        }
        .ignoresSafeArea()
    }

    private func fallbackBackdrop(size: CGSize) -> some View {
        let startColor = Color(hex: settings.waveformColorStart)
        let endColor = Color(hex: settings.waveformColorEnd)
        let maxDim = max(size.width, size.height)

        return ZStack {
            LinearGradient(
                stops: [
                    .init(color: Color(hex: "#070707"), location: 0.0),
                    .init(color: Color(hex: "#121216"), location: 0.52),
                    .init(color: Color(hex: "#030303"), location: 1.0)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [startColor.opacity(0.34), .clear],
                center: UnitPoint(x: 0.25, y: 0.25),
                startRadius: 0,
                endRadius: maxDim * 0.34
            )
            RadialGradient(
                colors: [endColor.opacity(0.32), .clear],
                center: UnitPoint(x: 0.75, y: 0.62),
                startRadius: 0,
                endRadius: maxDim * 0.38
            )
        }
    }
}
