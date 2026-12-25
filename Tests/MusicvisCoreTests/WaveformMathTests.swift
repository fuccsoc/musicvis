import Foundation
import Testing
@testable import MusicvisCore

@Suite("Waveform math")
struct WaveformMathTests {
    private func sineWave(length: Int, cycles: Double) -> [Double] {
        (0..<length).map { index in
            sin((2.0 * Double.pi * Double(index) * cycles) / Double(length))
        }
    }

    @Test func ordersSpectrumBucketsFromLowToHighFrequencies() {
        let lowTone = sineWave(length: 512, cycles: 4)
        let highTone = sineWave(length: 512, cycles: 96)
        let lowSpectrum = WaveformMath.calculateSpectrumBuckets(samples: lowTone, bucketCount: 24)
        let highSpectrum = WaveformMath.calculateSpectrumBuckets(samples: highTone, bucketCount: 24)
        let lowPeak = lowSpectrum.enumerated().max(by: { $0.element < $1.element })?.offset ?? -1
        let highPeak = highSpectrum.enumerated().max(by: { $0.element < $1.element })?.offset ?? -1

        #expect(lowPeak < highPeak)
    }

    @Test func keepsSpectrumBucketsBelowHardClippingForSteadyTone() {
        let tone = sineWave(length: 512, cycles: 8)
        let spectrum = WaveformMath.calculateSpectrumBuckets(samples: tone, bucketCount: 48)

        #expect(spectrum.filter { $0 >= 1.0 }.isEmpty)
    }

    @Test func keepsDenseSpectrumBucketsPopulatedWhenFftBinsAreAvailable() {
        let tone = sineWave(length: 1024, cycles: 12)
        let spectrum = WaveformMath.calculateSpectrumBuckets(samples: tone, bucketCount: 384)

        #expect(spectrum.count == 384)
    }

    @Test func usesLongerSampleWindowsForLowFrequencyDetail() {
        let tone = sineWave(length: 4096, cycles: 8)
        let spectrum = WaveformMath.calculateSpectrumBuckets(samples: tone, bucketCount: 384)

        #expect(spectrum.count == 384)
        #expect((spectrum.prefix(32).max() ?? 0) > 0)
    }

    @Test func canAttenuateLowFrequencyBuckets() {
        let tone = sineWave(length: 512, cycles: 4)
        let fullBass = WaveformMath.calculateSpectrumBuckets(samples: tone, bucketCount: 48, bassLevel: 1.0)
        let reducedBass = WaveformMath.calculateSpectrumBuckets(samples: tone, bucketCount: 48, bassLevel: 0.45)

        #expect((reducedBass.prefix(12).max() ?? 0) < (fullBass.prefix(12).max() ?? 0))
    }

    @Test func autoScalesQuietSpectrumBucketsWithoutHardClipping() {
        let values = [Double](repeating: 0.08, count: 24)
        let result = WaveformMath.autoScaleSpectrumBuckets(
            values: values,
            state: AutoScaleState(),
            options: AutoScaleOptions(strength: 1.0, maxGain: 1.5)
        )

        let maxVal = result.values.max() ?? 0
        #expect(maxVal > 0.08)
        #expect(maxVal <= 0.12 + 1e-9)
    }

    @Test func keepsBassMatchingBounded() {
        let values = [0.03, 0.04, 0.03] + [Double](repeating: 0.25, count: 21)
        let result = WaveformMath.autoScaleSpectrumBuckets(
            values: values,
            state: AutoScaleState(),
            options: AutoScaleOptions(strength: 1.0, maxGain: 1.0)
        )

        #expect((result.values.prefix(3).max() ?? 0) < 0.06)
    }

    @Test func smoothsWaveforms() {
        #expect(
            WaveformMath.smoothWaveform(previous: [1, 0], current: [0, 1], smoothing: 0.5) == [0.5, 0.5]
        )
    }

    @Test func resizesSmoothedWaveformsWhenBucketCountChanges() {
        let shrunk = WaveformMath.smoothWaveform(previous: [1, 1, 1, 1, 1, 1], current: [0, 0, 0], smoothing: 0.5)
        #expect(shrunk == [0.5, 0.5, 0.5])

        let grown = WaveformMath.smoothWaveform(previous: [1, 0], current: [0, 0, 0, 0], smoothing: 0.5)
        #expect(grown.count == 4)
        #expect(grown[0] == 0.5)
        #expect(grown[3] == 0.0)
    }
}
