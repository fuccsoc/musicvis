import Accelerate
import Foundation

public struct AutoScaleState: Equatable, Sendable {
    public var peak: Double
    public var bassPeak: Double
    public var bodyPeak: Double

    public init(peak: Double = 0, bassPeak: Double = 0, bodyPeak: Double = 0) {
        self.peak = peak
        self.bassPeak = bassPeak
        self.bodyPeak = bodyPeak
    }
}

public struct AutoScaleOptions: Equatable, Sendable {
    public var strength: Double
    public var maxGain: Double
    public var targetPeak: Double

    public init(strength: Double, maxGain: Double, targetPeak: Double = 0.72) {
        self.strength = strength
        self.maxGain = maxGain
        self.targetPeak = targetPeak
    }
}

public enum WaveformMath {
    private final class FFTCacheEntry {
        let log2n: vDSP_Length
        let setup: FFTSetupD
        let window: [Double]

        init(size: Int) {
            self.log2n = vDSP_Length(Int(round(log2(Double(size)))))
            self.setup = vDSP_create_fftsetupD(log2n, FFTRadix(kFFTRadix2))!
            var w = [Double](repeating: 0, count: size)
            let denom = Double(size - 1)
            for i in 0..<size {
                w[i] = 0.5 * (1.0 - cos((2.0 * Double.pi * Double(i)) / denom))
            }
            self.window = w
        }

        deinit {
            vDSP_destroy_fftsetupD(setup)
        }
    }

    private static let cacheLock = NSLock()
    private static var fftCache: [Int: FFTCacheEntry] = [:]

    private static func fftEntry(for size: Int) -> FFTCacheEntry {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let existing = fftCache[size] {
            return existing
        }
        let entry = FFTCacheEntry(size: size)
        fftCache[size] = entry
        return entry
    }

    private static func nextPowerOfTwo(_ value: Int) -> Int {
        var power = 1
        while power < value {
            power <<= 1
        }
        return power
    }

    private static func frequencyBucketEdges(bucketCount: Int, minBin: Int, maxExclusiveBin: Int) -> [Int] {
        let availableBins = maxExclusiveBin - minBin
        let safeBucketCount = max(1, min(bucketCount, availableBins))
        var edges = [Int]()
        edges.reserveCapacity(safeBucketCount + 1)
        edges.append(minBin)

        for index in 1..<safeBucketCount {
            let ratio = Double(index) / Double(safeBucketCount)
            let raw = Double(minBin) * pow(Double(maxExclusiveBin) / Double(minBin), ratio)
            let minEdge = edges[index - 1] + 1
            let maxEdge = maxExclusiveBin - (safeBucketCount - index)
            edges.append(max(minEdge, min(maxEdge, Int(raw.rounded()))))
        }

        edges.append(maxExclusiveBin)
        return edges
    }

    /// Computes logarithmically spaced spectrum buckets using Accelerate's vDSP FFT.
    public static func calculateSpectrumBuckets(
        samples: [Double],
        bucketCount: Int,
        bassLevel: Double = 0.62
    ) -> [Double] {
        guard !samples.isEmpty, bucketCount > 0 else {
            return []
        }

        let fftSize = max(64, min(4096, nextPowerOfTwo(samples.count)))
        let halfN = fftSize / 2
        let entry = fftEntry(for: fftSize)

        var windowed = [Double](repeating: 0, count: fftSize)
        let copyCount = min(samples.count, fftSize)
        for i in 0..<copyCount {
            windowed[i] = samples[i] * entry.window[i]
        }

        var realp = [Double](repeating: 0, count: halfN)
        var imagp = [Double](repeating: 0, count: halfN)

        windowed.withUnsafeBufferPointer { inputPtr in
            realp.withUnsafeMutableBufferPointer { realBuf in
                imagp.withUnsafeMutableBufferPointer { imagBuf in
                    var split = DSPDoubleSplitComplex(realp: realBuf.baseAddress!, imagp: imagBuf.baseAddress!)
                    inputPtr.baseAddress!.withMemoryRebound(to: DSPDoubleComplex.self, capacity: halfN) { complexPtr in
                        vDSP_ctozD(complexPtr, 2, &split, 1, vDSP_Length(halfN))
                    }
                    vDSP_fft_zripD(entry.setup, &split, 1, entry.log2n, FFTDirection(kFFTDirection_Forward))
                }
            }
        }

        // Apple vDSP real forward FFT scales results by 2x relative to standard DFT.
        // For k in 1..<halfN, magnitude = 0.5 * sqrt(realp[k]^2 + imagp[k]^2).
        var magnitudes = [Double](repeating: 0, count: halfN)
        for k in 1..<halfN {
            magnitudes[k] = 0.5 * hypot(realp[k], imagp[k])
        }

        let minBin = 1
        let edges = frequencyBucketEdges(bucketCount: bucketCount, minBin: minBin, maxExclusiveBin: halfN)
        let effectiveBucketCount = edges.count - 1
        var output = [Double](repeating: 0, count: effectiveBucketCount)

        for bucketIndex in 0..<effectiveBucketCount {
            let startBin = edges[bucketIndex]
            let endBin = edges[bucketIndex + 1]
            var energy = 0.0
            var count = 0
            for bin in startBin..<endBin {
                let mag = magnitudes[bin]
                energy += mag * mag
                count += 1
            }
            let rms = sqrt(energy / Double(max(1, count)))
            let bucketRatio = Double(bucketIndex) / Double(max(1, effectiveBucketCount - 1))
            let bassRolloff = bassLevel + (1.0 - bassLevel) * min(1.0, bucketRatio / 0.38)
            let normalized = (rms / (Double(fftSize) * 0.22)) * bassRolloff
            output[bucketIndex] = min(1.0, pow(normalized, 0.62))
        }

        var smoothed = [Double](repeating: 0, count: effectiveBucketCount)
        for index in 0..<effectiveBucketCount {
            let previous = index > 0 ? output[index - 1] : output[index]
            let current = output[index]
            let next = index + 1 < effectiveBucketCount ? output[index + 1] : output[index]
            smoothed[index] = previous * 0.18 + current * 0.64 + next * 0.18
        }
        return smoothed
    }

    private static func clamp(_ value: Double, min minVal: Double, max maxVal: Double) -> Double {
        Swift.max(minVal, Swift.min(maxVal, value))
    }

    private static func percentile(_ values: [Double], ratio: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let index = Swift.max(0, Swift.min(sorted.count - 1, Int(floor(Double(sorted.count - 1) * ratio))))
        return sorted[index]
    }

    private static func smoothEnvelope(previous: Double, current: Double, attack: Double, release: Double) -> Double {
        let amount = current > previous ? attack : release
        return previous * (1.0 - amount) + current * amount
    }

    public static func autoScaleSpectrumBuckets(
        values: [Double],
        state: AutoScaleState,
        options: AutoScaleOptions
    ) -> (values: [Double], state: AutoScaleState) {
        guard !values.isEmpty else {
            return (values, state)
        }

        let strength = clamp(options.strength, min: 0, max: 1)
        if strength == 0 {
            return (values, state)
        }

        let targetPeak = options.targetPeak
        let maxGain = max(1.0, options.maxGain)
        let maxValue = values.max() ?? 0
        let activePeak = max(percentile(values, ratio: 0.92), maxValue * 0.72, 0.035)
        let bassEnd = max(1, Int(floor(Double(values.count) * 0.28)))
        let bodyStart = min(values.count - 1, Int(floor(Double(values.count) * 0.34)))
        let bassPeak = max(values[0..<bassEnd].max() ?? 0, 0.025)
        let bodyPeak = max(values[bodyStart..<values.count].max() ?? 0, 0.025)

        let nextState = AutoScaleState(
            peak: smoothEnvelope(
                previous: state.peak != 0 ? state.peak : activePeak,
                current: activePeak,
                attack: 0.34,
                release: 0.035
            ),
            bassPeak: smoothEnvelope(
                previous: state.bassPeak != 0 ? state.bassPeak : bassPeak,
                current: bassPeak,
                attack: 0.3,
                release: 0.045
            ),
            bodyPeak: smoothEnvelope(
                previous: state.bodyPeak != 0 ? state.bodyPeak : bodyPeak,
                current: bodyPeak,
                attack: 0.3,
                release: 0.045
            )
        )

        let rawGain = clamp(targetPeak / max(0.035, nextState.peak), min: 0.78, max: maxGain)
        let gain = 1.0 + (rawGain - 1.0) * strength
        let rawBassGain = clamp(nextState.bodyPeak / max(0.025, nextState.bassPeak), min: 0.72, max: 1.28)
        let bassGain = 1.0 + (rawBassGain - 1.0) * strength * 0.72

        let scaled = values.enumerated().map { index, value in
            let lowRatio = 1.0 - clamp(Double(index) / max(1.0, Double(values.count) * 0.36), min: 0, max: 1)
            let bandGain = 1.0 + (bassGain - 1.0) * lowRatio
            return clamp(value * gain * bandGain, min: 0, max: 0.98)
        }

        return (scaled, nextState)
    }

    public static func smoothWaveform(previous: [Double], current: [Double], smoothing: Double) -> [Double] {
        let clamped = clamp(smoothing, min: 0, max: 0.95)
        let length = current.count
        var next = [Double](repeating: 0, count: length)
        let sameLength = previous.count == length

        for index in 0..<length {
            let prevValue: Double
            if sameLength {
                prevValue = previous[index]
            } else if !previous.isEmpty {
                let mappedIndex = Int((Double(index * (previous.count - 1)) / Double(max(1, length - 1))).rounded())
                prevValue = previous[mappedIndex]
            } else {
                prevValue = 0
            }
            next[index] = prevValue * clamped + current[index] * (1.0 - clamped)
        }
        return next
    }
}
