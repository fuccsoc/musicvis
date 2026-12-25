import AudioToolbox
import CoreAudio
import Foundation
import MusicvisCore

/// Lock-protected latest audio frame shared between Core Audio's tap IOProc queue
/// and the display-rate visualizer loop — zero JSON serialization, zero IPC.
final class AudioSampleBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Double] = []
    private var generation: UInt64 = 0
    private var updatedAt: CFAbsoluteTime = 0

    func write(_ newSamples: [Double], at timestamp: CFAbsoluteTime) {
        lock.lock()
        samples = newSamples
        generation &+= 1
        updatedAt = timestamp
        lock.unlock()
    }

    func clear() {
        lock.lock()
        samples = []
        generation &+= 1
        updatedAt = 0
        lock.unlock()
    }

    func snapshot() -> (samples: [Double], generation: UInt64, updatedAt: CFAbsoluteTime) {
        lock.lock()
        defer { lock.unlock() }
        return (samples, generation, updatedAt)
    }
}

/// Captures system audio using macOS 14.2+ Core Audio Process Tap (`AudioHardwareCreateProcessTap`).
///
/// Key advantages over ScreenCaptureKit:
/// - Requests only "System Audio Recording Only" (`NSAudioCaptureUsageDescription`), not Screen Recording.
/// - Uses a tap-only private aggregate device with NO physical input/output subdevices,
///   so Bluetooth headphones remain in high-quality A2DP stereo mode instead of switching to HFP call mode.
final class AudioCaptureService: @unchecked Sendable {
    let sampleBuffer = AudioSampleBuffer()
    var onStatusChange: (@Sendable (AudioStatus) -> Void)?

    private let queue = DispatchQueue(label: "musicvis.audio-capture", qos: .userInteractive)
    private let windowSize = 2048

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var isRunning = false

    private var ringBuffer: [Double] = []
    private var ringWriteIndex = 0
    private var ringFilledCount = 0
    private var lastEmit: CFAbsoluteTime = 0
    private var lastDebugEmit: CFAbsoluteTime = 0

    deinit {
        teardownLocked()
    }

    func start() {
        queue.async { [weak self] in
            self?.startLocked()
        }
    }

    func restart() {
        queue.async { [weak self] in
            guard let self else { return }
            self.teardownLocked()
            self.sampleBuffer.clear()
            self.startLocked()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.teardownLocked()
            self.sampleBuffer.clear()
            self.debugLog("capture stopped")
            self.onStatusChange?(.stopped)
        }
    }

    private func startLocked() {
        guard !isRunning else { return }
        debugLog("start requested (Core Audio Process Tap)")

        guard #available(macOS 14.2, *) else {
            onStatusChange?(.error("System Audio Recording requires macOS 14.2 or newer"))
            return
        }

        ringBuffer = [Double](repeating: 0, count: windowSize)
        ringWriteIndex = 0
        ringFilledCount = 0
        lastEmit = 0

        let excludedProcesses = currentProcessAudioObjectIDs()
        let tapDescription = CATapDescription(monoGlobalTapButExcludeProcesses: excludedProcesses)
        tapDescription.name = "musicvis"
        tapDescription.uuid = UUID()
        tapDescription.isPrivate = true
        tapDescription.isExclusive = true
        tapDescription.muteBehavior = .unmuted

        var newTapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(tapDescription, &newTapID)
        guard tapStatus == noErr, newTapID != AudioObjectID(kAudioObjectUnknown) else {
            debugLog("AudioHardwareCreateProcessTap failed status=\(tapStatus)")
            if tapStatus == kAudioHardwareIllegalOperationError || tapStatus == OSStatus(kAudioDeviceUnsupportedFormatError) {
                onStatusChange?(.permissionDenied)
            } else {
                onStatusChange?(.error("System audio tap failed (OSStatus \(tapStatus))"))
            }
            return
        }
        tapID = newTapID
        debugLog("process tap created id=\(newTapID) uuid=\(tapDescription.uuid.uuidString)")

        // Tap-only private aggregate device: NO hardware input or output subdevices,
        // so Core Audio never touches Bluetooth HFP/microphone profiles.
        let subTapConfig: [String: Any] = [
            kAudioSubTapUIDKey: tapDescription.uuid.uuidString,
            kAudioSubTapDriftCompensationKey: true
        ]
        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey: "musicvis-audio-tap",
            kAudioAggregateDeviceUIDKey: "com.fuccsoc.musicvis.tap.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [subTapConfig]
        ]

        var newAggregateID = AudioObjectID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &newAggregateID)
        guard aggStatus == noErr, newAggregateID != AudioObjectID(kAudioObjectUnknown) else {
            debugLog("AudioHardwareCreateAggregateDevice failed status=\(aggStatus)")
            teardownLocked()
            onStatusChange?(.error("Failed to create audio tap device (OSStatus \(aggStatus))"))
            return
        }
        aggregateDeviceID = newAggregateID
        debugLog("aggregate device created id=\(newAggregateID)")

        let streamFormat = readTapStreamFormat(tapID: newTapID)
        debugLog(
            "tap format sampleRate=\(streamFormat.mSampleRate) channels=\(streamFormat.mChannelsPerFrame) bits=\(streamFormat.mBitsPerChannel) flags=\(streamFormat.mFormatFlags)"
        )

        var newIOProcID: AudioDeviceIOProcID?
        let procStatus = AudioDeviceCreateIOProcIDWithBlock(
            &newIOProcID,
            newAggregateID,
            queue
        ) { [weak self] _, inInputData, _, _, _ in
            self?.handleInputBufferList(inInputData)
        }

        guard procStatus == noErr, let newIOProcID else {
            debugLog("AudioDeviceCreateIOProcIDWithBlock failed status=\(procStatus)")
            teardownLocked()
            onStatusChange?(.error("Failed to attach audio callback (OSStatus \(procStatus))"))
            return
        }
        ioProcID = newIOProcID

        let startStatus = AudioDeviceStart(newAggregateID, newIOProcID)
        guard startStatus == noErr else {
            debugLog("AudioDeviceStart failed status=\(startStatus)")
            teardownLocked()
            if startStatus == kAudioHardwareIllegalOperationError {
                onStatusChange?(.permissionDenied)
            } else {
                onStatusChange?(.error("Failed to start system audio tap (OSStatus \(startStatus))"))
            }
            return
        }

        isRunning = true
        debugLog("capture started")
        onStatusChange?(.started)
    }

    private func teardownLocked() {
        if let ioProcID, aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
            if isRunning {
                AudioDeviceStop(aggregateDeviceID, ioProcID)
            }
            AudioDeviceDestroyIOProcID(aggregateDeviceID, ioProcID)
            self.ioProcID = nil
        }
        isRunning = false

        if aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != AudioObjectID(kAudioObjectUnknown) {
            if #available(macOS 14.2, *) {
                AudioHardwareDestroyProcessTap(tapID)
            }
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    private func currentProcessAudioObjectIDs() -> [AudioObjectID] {
        var pid = ProcessInfo.processInfo.processIdentifier
        var processObject = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            UInt32(MemoryLayout<pid_t>.size),
            &pid,
            &size,
            &processObject
        )
        if status == noErr, processObject != AudioObjectID(kAudioObjectUnknown) {
            return [processObject]
        }
        return []
    }

    private func readTapStreamFormat(tapID: AudioObjectID) -> AudioStreamBasicDescription {
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &format)
        return format
    }

    private func handleInputBufferList(_ bufferListPointer: UnsafePointer<AudioBufferList>) {
        let bufferList = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: bufferListPointer))
        guard !bufferList.isEmpty else { return }

        // Extract mono float32 samples (handles mono, interleaved stereo, or non-interleaved buffers).
        var appendedFrames = 0
        var peak: Double = 0

        if bufferList.count == 1 {
            let buffer = bufferList[0]
            guard let mData = buffer.mData, buffer.mDataByteSize > 0 else { return }
            let channels = max(1, Int(buffer.mNumberChannels))
            let totalFloats = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            let frameCount = totalFloats / channels
            guard frameCount > 0 else { return }

            let ptr = mData.assumingMemoryBound(to: Float.self)
            for frame in 0..<frameCount {
                var sum: Double = 0
                let base = frame * channels
                for ch in 0..<channels {
                    sum += Double(ptr[base + ch])
                }
                let sample = max(-1.0, min(1.0, sum / Double(channels)))
                peak = max(peak, abs(sample))
                appendToRing(sample)
            }
            appendedFrames = frameCount
        } else {
            // Non-interleaved multi-channel buffers: average across channels per frame.
            guard let firstData = bufferList[0].mData else { return }
            let frameCount = Int(bufferList[0].mDataByteSize) / MemoryLayout<Float>.size
            guard frameCount > 0 else { return }

            let channelPointers = bufferList.compactMap { buf -> UnsafePointer<Float>? in
                guard let data = buf.mData, Int(buf.mDataByteSize) >= frameCount * MemoryLayout<Float>.size else {
                    return nil
                }
                return UnsafePointer(data.assumingMemoryBound(to: Float.self))
            }
            let channelCount = max(1, channelPointers.count)
            _ = firstData

            for frame in 0..<frameCount {
                var sum: Double = 0
                for ptr in channelPointers {
                    sum += Double(ptr[frame])
                }
                let sample = max(-1.0, min(1.0, sum / Double(channelCount)))
                peak = max(peak, abs(sample))
                appendToRing(sample)
            }
            appendedFrames = frameCount
        }

        guard appendedFrames > 0 else { return }

        let now = CFAbsoluteTimeGetCurrent()
        if now - lastEmit < (1.0 / 60.0) {
            return
        }
        lastEmit = now

        let ordered = readOrderedRing()
        if now - lastDebugEmit >= 2.0 {
            lastDebugEmit = now
            debugLog("audio tap frames=\(appendedFrames) emitted=\(ordered.count) peak=\(String(format: "%.4f", peak))")
        }

        sampleBuffer.write(ordered, at: now)
    }

    private func appendToRing(_ sample: Double) {
        ringBuffer[ringWriteIndex] = sample
        ringWriteIndex = (ringWriteIndex + 1) % windowSize
        if ringFilledCount < windowSize {
            ringFilledCount += 1
        }
    }

    private func readOrderedRing() -> [Double] {
        guard ringFilledCount > 0 else { return [] }
        if ringFilledCount < windowSize {
            return Array(ringBuffer[0..<ringFilledCount])
        }
        var output = [Double]()
        output.reserveCapacity(windowSize)
        output.append(contentsOf: ringBuffer[ringWriteIndex..<windowSize])
        if ringWriteIndex > 0 {
            output.append(contentsOf: ringBuffer[0..<ringWriteIndex])
        }
        return output
    }

    private func debugLog(_ message: String) {
        MusicvisLogger.debug("audio-helper", message, envKey: "MUSICVIS_DEBUG_AUDIO")
    }
}
