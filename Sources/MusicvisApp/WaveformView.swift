import Foundation
import MusicvisCore
import SwiftUI

/// Holds mutable per-frame smoothing & FFT state outside SwiftUI's `@Published` diffing
/// so 60/120fps rendering causes zero SwiftUI view-hierarchy rebuilds.
final class WaveformRenderState: ObservableObject {
    var smoothed: [Double] = []
    var target: [Double] = []
    var autoScaleState = AutoScaleState()
    var lastSampleGeneration: UInt64 = .max
    var lastFFTConfigHash: Int = 0

    func step(audioBuffer: AudioSampleBuffer, settings: AppSettings, frameTime: TimeInterval) -> [Double] {
        _ = frameTime
        let bucketCount = max(12, min(384, Int(floor(settings.spectrumBucketCount))))
        let snapshot = audioBuffer.snapshot()
        let now = CFAbsoluteTimeGetCurrent()
        let isFreshAudio = !snapshot.samples.isEmpty && (now - snapshot.updatedAt) < 0.35

        var hasher = Hasher()
        hasher.combine(bucketCount)
        hasher.combine(settings.sensitivity)
        hasher.combine(settings.bassLevel)
        hasher.combine(settings.autoScaleStrength)
        hasher.combine(settings.autoScaleMaxGain)
        let configHash = hasher.finalize()

        if isFreshAudio {
            if snapshot.generation != lastSampleGeneration || configHash != lastFFTConfigHash {
                lastSampleGeneration = snapshot.generation
                lastFFTConfigHash = configHash

                let sensitivity = settings.sensitivity
                let normalized = snapshot.samples.map { max(-1.0, min(1.0, $0 * sensitivity)) }
                let buckets = WaveformMath.calculateSpectrumBuckets(
                    samples: normalized,
                    bucketCount: bucketCount,
                    bassLevel: settings.bassLevel
                )
                let scaled = WaveformMath.autoScaleSpectrumBuckets(
                    values: buckets,
                    state: autoScaleState,
                    options: AutoScaleOptions(
                        strength: settings.autoScaleStrength,
                        maxGain: settings.autoScaleMaxGain
                    )
                )
                autoScaleState = scaled.state
                target = scaled.values.isEmpty
                    ? [Double](repeating: settings.idleAmplitude, count: bucketCount)
                    : scaled.values
            }
        } else {
            if target.count != bucketCount || target.first != settings.idleAmplitude {
                target = [Double](repeating: settings.idleAmplitude, count: bucketCount)
            }
        }

        smoothed = WaveformMath.smoothWaveform(
            previous: smoothed,
            current: target,
            smoothing: settings.smoothing
        )
        return smoothed
    }
}

struct WaveformView: View {
    let audioBuffer: AudioSampleBuffer
    let settings: AppSettings
    let containerSize: CGSize

    @StateObject private var renderState = WaveformRenderState()

    var body: some View {
        let bleed = settings.waveformGlow + settings.lineWidth + 8
        let horizontalPadding = min(48, max(16, containerSize.width * 0.04))
        let availableWidth = max(0, containerSize.width - horizontalPadding * 2)
        let boxWidth = availableWidth * (settings.waveformWidthPercent / 100.0)
        // Let the Height slider scale smoothly across the entire 40...320 range on 720p+ windows
        // without pushing lyrics/track info off the bottom edge.
        let maxAmplitude = max(40.0, containerSize.height * 0.48)
        let effectiveAmplitude = min(settings.waveformHeight, maxAmplitude)
        let layoutHeight = min(effectiveAmplitude * 2.0, max(120.0, containerSize.height * 0.56))
        let canvasHeight = effectiveAmplitude * 2.0 + bleed * 2

        TimelineView(.animation) { timeline in
            let frameTime = timeline.date.timeIntervalSinceReferenceDate
            Canvas(opaque: false, rendersAsynchronously: false) { context, size in
                let values = renderState.step(
                    audioBuffer: audioBuffer,
                    settings: settings,
                    frameTime: frameTime
                )
                guard values.count >= 2, size.width > 0, size.height > 0 else { return }

                let drawWidth = max(0, size.width - bleed * 2)
                let drawHeight = max(0, size.height - bleed * 2)
                let centerY = size.height / 2.0
                let amplitude = min(effectiveAmplitude, drawHeight / 2.0)
                let segmentWidth = drawWidth / Double(max(1, values.count - 1))

                var path = Path()
                for (index, value) in values.enumerated() {
                    let x = bleed + Double(index) * segmentWidth
                    let y = centerY - value * amplitude
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
                for index in stride(from: values.count - 1, through: 0, by: -1) {
                    let x = bleed + Double(index) * segmentWidth
                    let y = centerY + values[index] * amplitude
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                path.closeSubpath()

                let startColor = Color(hex: settings.waveformColorStart)
                let endColor = Color(hex: settings.waveformColorEnd)

                let strokeGradient = Gradient(colors: [startColor, endColor])
                let fillGradient = Gradient(stops: [
                    .init(color: startColor, location: 0.0),
                    .init(color: endColor, location: 0.5),
                    .init(color: startColor, location: 1.0)
                ])

                context.drawLayer { layerCtx in
                    if settings.waveformGlow > 0.5 {
                        layerCtx.addFilter(.shadow(color: endColor.opacity(0.95), radius: settings.waveformGlow * 0.45))
                    }

                    if settings.waveformFillOpacity > 0.001 {
                        layerCtx.opacity = settings.waveformFillOpacity
                        layerCtx.fill(
                            path,
                            with: .linearGradient(
                                fillGradient,
                                startPoint: CGPoint(x: 0, y: centerY - amplitude),
                                endPoint: CGPoint(x: 0, y: centerY + amplitude)
                            )
                        )
                    }

                    layerCtx.opacity = 1.0
                    layerCtx.stroke(
                        path,
                        with: .linearGradient(
                            strokeGradient,
                            startPoint: CGPoint(x: bleed, y: 0),
                            endPoint: CGPoint(x: bleed + drawWidth, y: 0)
                        ),
                        style: StrokeStyle(
                            lineWidth: settings.lineWidth,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
                }
            }
            .frame(width: boxWidth + bleed * 2, height: canvasHeight)
        }
        .frame(width: boxWidth, height: layoutHeight)
        .allowsHitTesting(false)
    }
}
