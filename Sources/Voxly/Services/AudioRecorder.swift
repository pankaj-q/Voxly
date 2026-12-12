import Accelerate
@preconcurrency import AVFoundation
import CoreAudio
import Foundation
import Observation

final class FrequencyAnalyzer: @unchecked Sendable {
    static let bandCount = 24
    private let fftSize = 512
    private let log2n: vDSP_Length = 9 // 2^9 = 512
    private let fftSetup: FFTSetup
    private var hannWindow: [Float]
    private var ringBuffer: [Float]
    private var ringIndex = 0
    private var isRingFilled = false

    init() {
        self.fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        self.hannWindow = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&hannWindow, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        self.ringBuffer = [Float](repeating: 0, count: fftSize)
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
    }

    func reset() {
        ringBuffer = [Float](repeating: 0, count: fftSize)
        ringIndex = 0
        isRingFilled = false
    }

    func pushSamples(_ newSamples: UnsafeBufferPointer<Float>) {
        for sample in newSamples {
            ringBuffer[ringIndex] = sample
            ringIndex += 1
            if ringIndex >= fftSize {
                ringIndex = 0
                isRingFilled = true
            }
        }
    }

    func computeBands() -> [Float] {
        var windowed = [Float](repeating: 0, count: fftSize)
        if isRingFilled {
            let tailCount = fftSize - ringIndex
            for i in 0..<tailCount {
                windowed[i] = ringBuffer[ringIndex + i]
            }
            for i in 0..<ringIndex {
                windowed[tailCount + i] = ringBuffer[i]
            }
        } else {
            for i in 0..<ringIndex {
                windowed[i] = ringBuffer[i]
            }
        }

        vDSP_vmul(windowed, 1, hannWindow, 1, &windowed, 1, vDSP_Length(fftSize))

        let halfN = fftSize / 2
        var realp = [Float](repeating: 0, count: halfN)
        var imagp = [Float](repeating: 0, count: halfN)
        var magnitudes = [Float](repeating: 0, count: halfN)

        realp.withUnsafeMutableBufferPointer { realBuf in
            imagp.withUnsafeMutableBufferPointer { imagBuf in
                var splitComplex = DSPSplitComplex(realp: realBuf.baseAddress!, imagp: imagBuf.baseAddress!)
                windowed.withUnsafeBufferPointer { winBuf in
                    winBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { complexPtr in
                        vDSP_ctoz(complexPtr, 2, &splitComplex, 1, vDSP_Length(halfN))
                    }
                }
                vDSP_fft_zrip(fftSetup, &splitComplex, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&splitComplex, 1, &magnitudes, 1, vDSP_Length(halfN))
            }
        }

        var scale = 1.0 / Float(fftSize)
        vDSP_vsmul(magnitudes, 1, &scale, &magnitudes, 1, vDSP_Length(halfN))

        let minFreq: Float = 62.5
        let maxFreq: Float = 7500.0
        let binHz: Float = 16000.0 / Float(fftSize)
        let bands = Self.bandCount
        var result = [Float](repeating: 0.06, count: bands)

        for b in 0..<bands {
            let t0 = Float(b) / Float(bands)
            let t1 = Float(b + 1) / Float(bands)
            let f0 = minFreq * pow(maxFreq / minFreq, t0)
            let f1 = minFreq * pow(maxFreq / minFreq, t1)

            let binStart = max(1, min(halfN - 1, Int(floor(f0 / binHz))))
            let binEnd = max(binStart, min(halfN - 1, Int(ceil(f1 / binHz))))

            var peak: Float = 0
            for bin in binStart...binEnd {
                if magnitudes[bin] > peak {
                    peak = magnitudes[bin]
                }
            }

            let tilt = 1.0 + (Float(b) / Float(bands - 1)) * 1.4
            let adjusted = peak * tilt

            let db = 20.0 * log10(max(adjusted, 1e-6))
            let normalized = (db + 58.0) / 46.0
            result[b] = min(1.0, max(0.06, normalized))
        }

        return result
    }
}

private final class AudioSampleBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var chunkCursor = 0
    private var isCapturing = false
    private var bufferHandler: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private let frequencyAnalyzer = FrequencyAnalyzer()
    private var latestBands: [Float] = Array(repeating: 0.06, count: FrequencyAnalyzer.bandCount)

    let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16000,
        channels: 1,
        interleaved: false
    )!

    func beginCapture(reserveCapacity capacity: Int = 16000 * 30, onConvertedBuffer: (@Sendable (AVAudioPCMBuffer) -> Void)? = nil) {
        lock.lock()
        samples.removeAll(keepingCapacity: true)
        samples.reserveCapacity(capacity)
        chunkCursor = 0
        bufferHandler = onConvertedBuffer
        frequencyAnalyzer.reset()
        latestBands = Array(repeating: 0.06, count: FrequencyAnalyzer.bandCount)
        isCapturing = true
        lock.unlock()
    }

    func appendAndAnalyze(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter, inputSampleRate: Double) {
        lock.lock()
        let active = isCapturing
        let handler = bufferHandler
        lock.unlock()
        guard active else { return }

        let ratio = 16000.0 / inputSampleRate
        let outCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let convertedBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
            return
        }

        var error: NSError?
        var consumed = false
        let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return buffer
        }

        let status = converter.convert(to: convertedBuffer, error: &error, withInputFrom: inputBlock)
        guard status != .error, error == nil,
              let channelData = convertedBuffer.floatChannelData?[0] else {
            return
        }

        let count = Int(convertedBuffer.frameLength)
        guard count > 0 else { return }

        handler?(convertedBuffer)

        let chunk = UnsafeBufferPointer(start: channelData, count: count)
        lock.lock()
        if isCapturing {
            samples.append(contentsOf: chunk)
            frequencyAnalyzer.pushSamples(chunk)
            let bands = frequencyAnalyzer.computeBands()
            for i in 0..<bands.count {
                latestBands[i] = max(latestBands[i] * 0.55, bands[i])
            }
        }
        lock.unlock()
    }

    func consumeBands() -> [Float] {
        lock.lock()
        let snapshot = latestBands
        for i in 0..<latestBands.count {
            latestBands[i] = max(0.06, latestBands[i] * 0.80)
        }
        lock.unlock()
        return snapshot
    }

    func popReadyChunk(minSamples: Int, maxSamples: Int) -> [Float]? {
        lock.lock()
        guard isCapturing, samples.count - chunkCursor >= minSamples else {
            lock.unlock()
            return nil
        }
        let cursor = chunkCursor
        let snapshotCount = samples.count
        let sliceCopy = Array(samples[cursor..<snapshotCount])
        lock.unlock()

        guard let relativeSplit = AudioRecorder.findBestSplitIndex(
            in: sliceCopy,
            minChunkSamples: minSamples,
            maxChunkSamples: maxSamples
        ) else {
            return nil
        }

        lock.lock()
        defer { lock.unlock() }
        guard isCapturing, cursor == chunkCursor, cursor + relativeSplit <= samples.count else {
            return nil
        }
        let chunk = Array(samples[cursor..<(cursor + relativeSplit)])
        chunkCursor = cursor + relativeSplit
        return chunk
    }

    func drainSamples() -> [Float] {
        drainSamplesWithTail().allSamples
    }

    func drainSamplesWithTail() -> (tailSamples: [Float], allSamples: [Float]) {
        lock.lock()
        isCapturing = false
        bufferHandler = nil
        let captured = samples
        let cursor = min(chunkCursor, captured.count)
        let tail = cursor > 0 ? Array(captured[cursor..<captured.count]) : captured
        samples.removeAll(keepingCapacity: false)
        chunkCursor = 0
        lock.unlock()
        return (tail, captured)
    }

    func snapshotSamples() -> [Float] {
        lock.lock()
        let copy = samples
        lock.unlock()
        return copy
    }

    func clear() {
        lock.lock()
        isCapturing = false
        bufferHandler = nil
        samples.removeAll(keepingCapacity: false)
        chunkCursor = 0
        frequencyAnalyzer.reset()
        latestBands = Array(repeating: 0.06, count: FrequencyAnalyzer.bandCount)
        lock.unlock()
    }
}

@MainActor
@Observable
final class AudioRecorder {
    private(set) var isRecording = false
    private(set) var waveformBars: [Float] = Array(repeating: 0.06, count: FrequencyAnalyzer.bandCount)
    private(set) var fiveBandLevels: [Float] = Array(repeating: 0.12, count: 5)
    private(set) var recordingDuration: TimeInterval = 0

    private var engine: AVAudioEngine?
    private var activeConverter: AVAudioConverter?
    private var preparedDeviceUID: String?
    private var configObserver: NSObjectProtocol?
    private let bufferStore = AudioSampleBuffer()
    private var startedAt: Date?
    private var meterTimer: Timer?

    func prewarm(deviceUID: String = "default") {
        guard !isRecording else { return }
        if engine != nil && preparedDeviceUID == deviceUID {
            return
        }
        teardownEngine()
        try? buildAndPrepareEngine(deviceUID: deviceUID)
    }

    func startRecording(
        deviceUID: String = "default",
        onConvertedBuffer: (@Sendable (AVAudioPCMBuffer) -> Void)? = nil
    ) throws {
        stopMeterOnly()

        if engine == nil || preparedDeviceUID != deviceUID {
            teardownEngine()
            try buildAndPrepareEngine(deviceUID: deviceUID)
        }

        activeConverter?.reset()
        bufferStore.beginCapture(onConvertedBuffer: onConvertedBuffer)

        do {
            try engine?.start()
        } catch {
            // Rebuild once if audio hardware route changed while idle
            teardownEngine()
            try buildAndPrepareEngine(deviceUID: deviceUID)
            bufferStore.beginCapture(onConvertedBuffer: onConvertedBuffer)
            try engine?.start()
        }

        startedAt = Date()
        recordingDuration = 0
        isRecording = true
        waveformBars = Array(repeating: 0.06, count: FrequencyAnalyzer.bandCount)
        fiveBandLevels = Array(repeating: 0.12, count: 5)

        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickMeter()
            }
        }
    }

    func popReadySpeechChunk(minSeconds: TimeInterval = 5.0, maxSeconds: TimeInterval = 12.0) -> [Float]? {
        guard isRecording else { return nil }
        let minSamples = max(16000 * 3, Int(minSeconds * 16000.0))
        let maxSamples = max(minSamples + 16000, Int(maxSeconds * 16000.0))
        return bufferStore.popReadyChunk(minSamples: minSamples, maxSamples: maxSamples)
    }

    func stopRecordingTail() -> (tailSamples: [Float], allSamples: [Float], duration: TimeInterval) {
        let duration = startedAt.map { Date().timeIntervalSince($0) } ?? 0
        stopEngineKeepPrepared()
        let drained = bufferStore.drainSamplesWithTail()
        return (drained.tailSamples, drained.allSamples, duration)
    }

    func stopRecording() -> (samples: [Float], duration: TimeInterval) {
        let result = stopRecordingTail()
        return (result.allSamples, result.duration)
    }

    func currentSamplesSnapshot() -> [Float] {
        bufferStore.snapshotSamples()
    }

    func cancelRecording() {
        stopEngineKeepPrepared()
        bufferStore.clear()
    }

    private func buildAndPrepareEngine(deviceUID: String) throws {
        let newEngine = AVAudioEngine()
        if deviceUID != "default",
           let device = Self.availableInputDevices().first(where: { $0.id == deviceUID }),
           let audioUnit = newEngine.inputNode.audioUnit {
            var devID = device.deviceID
            AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &devID,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
        }

        let inputNode = newEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw NSError(
                domain: "Voxly.AudioRecorder",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "No active microphone input format available."]
            )
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: bufferStore.targetFormat) else {
            throw NSError(
                domain: "Voxly.AudioRecorder",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Could not initialize audio format converter."]
            )
        }

        let store = bufferStore
        let sampleRate = inputFormat.sampleRate
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, _ in
            store.appendAndAnalyze(buffer, converter: converter, inputSampleRate: sampleRate)
        }

        newEngine.prepare()
        engine = newEngine
        activeConverter = converter
        preparedDeviceUID = deviceUID

        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: newEngine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isRecording else { return }
                let uid = self.preparedDeviceUID ?? "default"
                self.teardownEngine()
                try? self.buildAndPrepareEngine(deviceUID: uid)
            }
        }
    }

    private func stopEngineKeepPrepared() {
        stopMeterOnly()
        engine?.stop()
        engine?.prepare()
        isRecording = false
        startedAt = nil
        waveformBars = Array(repeating: 0.06, count: FrequencyAnalyzer.bandCount)
        fiveBandLevels = Array(repeating: 0.12, count: 5)
    }

    private func stopMeterOnly() {
        meterTimer?.invalidate()
        meterTimer = nil
    }

    private func teardownEngine() {
        stopMeterOnly()
        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
            self.configObserver = nil
        }
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        activeConverter = nil
        preparedDeviceUID = nil
        isRecording = false
        startedAt = nil
    }

    static func normalizeSpeechAudio(_ samples: [Float]) -> [Float] {
        guard samples.count > 64 else { return samples }

        // 1. Remove DC offset so silent intervals stay centered at zero
        var working = samples
        var mean: Float = 0
        vDSP_meanv(working, 1, &mean, vDSP_Length(working.count))
        if abs(mean) > 1e-6 {
            var negMean = -mean
            vDSP_vsadd(working, 1, &negMean, &working, 1, vDSP_Length(working.count))
        }

        // 2. Apply lightweight 80 Hz single-pole high-pass filter (at 16 kHz) to remove fan/desk/key-press rumble
        let alpha: Float = 0.969
        var filtered = [Float](repeating: 0, count: working.count)
        var prevX = working[0]
        var prevY: Float = 0
        for i in 1..<working.count {
            let x = working[i]
            let y = alpha * (prevY + x - prevX)
            filtered[i] = y
            prevX = x
            prevY = y
        }

        // 3. Trim leading/trailing silence via 20ms RMS frames so isolated key-click spikes don't anchor bounds
        let frameSize = 320 // 20ms @ 16kHz
        let activeFrameThreshold: Float = 0.004
        let frameCount = filtered.count / frameSize
        guard frameCount > 0 else { return filtered }

        var frameRMSList = [Float](repeating: 0, count: frameCount)
        filtered.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for f in 0..<frameCount {
                var r: Float = 0
                vDSP_rmsqv(base.advanced(by: f * frameSize), 1, &r, vDSP_Length(frameSize))
                frameRMSList[f] = r
            }
        }

        guard let firstActiveFrame = frameRMSList.firstIndex(where: { $0 > activeFrameThreshold }),
              let lastActiveFrame = frameRMSList.lastIndex(where: { $0 > activeFrameThreshold }) else {
            // Pure silence / ultra-low noise floor: do not amplify
            return filtered
        }

        let padSamples = 2880 // 180ms padding around active speech
        let startIdx = max(0, firstActiveFrame * frameSize - padSamples)
        let endIdx = min(filtered.count - 1, (lastActiveFrame + 1) * frameSize + padSamples - 1)
        var trimmed = Array(filtered[startIdx...endIdx])

        // 4. Measure active-speech RMS (robust against pause intervals) and normalize cleanly
        let activeFramesRMS = frameRMSList.filter { $0 > activeFrameThreshold }
        let speechRMS: Float
        if !activeFramesRMS.isEmpty {
            speechRMS = activeFramesRMS.reduce(0, +) / Float(activeFramesRMS.count)
        } else {
            var totalRMS: Float = 0
            vDSP_rmsqv(trimmed, 1, &totalRMS, vDSP_Length(trimmed.count))
            speechRMS = totalRMS
        }

        var rawPeak: Float = 0
        vDSP_maxmgv(trimmed, 1, &rawPeak, vDSP_Length(trimmed.count))

        if speechRMS > 0.0018 && rawPeak > 0.004 {
            // Target healthy speech RMS (~0.16) without allowing a single transient spike to keep voice quiet
            var gain = min(14.0, max(1.0, 0.16 / speechRMS))
            if rawPeak * gain < 0.35 {
                gain = min(14.0, max(gain, 0.50 / rawPeak))
            }
            if gain > 1.02 {
                vDSP_vsmul(trimmed, 1, &gain, &trimmed, 1, vDSP_Length(trimmed.count))
            }

            // Soft-knee limiter above 0.85 so transients never hard-clip above 0.95
            for i in 0..<trimmed.count {
                let x = trimmed[i]
                let ax = abs(x)
                if ax > 0.85 {
                    let limited = 0.85 + 0.10 * tanh((ax - 0.85) / 0.10)
                    trimmed[i] = x >= 0 ? min(0.95, limited) : -min(0.95, limited)
                }
            }
        }

        return trimmed
    }

    nonisolated static func hasActiveSpeech(in samples: [Float]) -> Bool {
        let frameSize = 320
        guard samples.count >= frameSize else { return false }

        var mean: Float = 0
        vDSP_meanv(samples, 1, &mean, vDSP_Length(samples.count))

        let frameCount = samples.count / frameSize
        var frameBuf = [Float](repeating: 0, count: frameSize)
        return samples.withUnsafeBufferPointer { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            for f in 0..<frameCount {
                var r: Float = 0
                if abs(mean) > 1e-4 {
                    var negMean = -mean
                    vDSP_vsadd(base.advanced(by: f * frameSize), 1, &negMean, &frameBuf, 1, vDSP_Length(frameSize))
                    vDSP_rmsqv(frameBuf, 1, &r, vDSP_Length(frameSize))
                } else {
                    vDSP_rmsqv(base.advanced(by: f * frameSize), 1, &r, vDSP_Length(frameSize))
                }
                if r > 0.0035 {
                    return true
                }
            }
            return false
        }
    }

    nonisolated static func findBestSplitIndex(
        in samples: [Float],
        minChunkSamples: Int = 16000 * 5,
        maxChunkSamples: Int = 16000 * 12
    ) -> Int? {
        guard samples.count >= minChunkSamples else { return nil }

        let frameSize = 320 // 20ms @ 16kHz
        let maxScanSamples = min(samples.count, maxChunkSamples)
        let frameCount = maxScanSamples / frameSize
        let minFrame = minChunkSamples / frameSize
        guard frameCount > minFrame + 7 else { return nil }

        // Remove DC offset on a scratch copy so quiet pauses measure accurately
        var centered = Array(samples[0..<(frameCount * frameSize)])
        var mean: Float = 0
        vDSP_meanv(centered, 1, &mean, vDSP_Length(centered.count))
        if abs(mean) > 1e-6 {
            var negMean = -mean
            vDSP_vsadd(centered, 1, &negMean, &centered, 1, vDSP_Length(centered.count))
        }

        var frameRMS = [Float](repeating: 0, count: frameCount)
        centered.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for f in 0..<frameCount {
                var r: Float = 0
                vDSP_rmsqv(base.advanced(by: f * frameSize), 1, &r, vDSP_Length(frameSize))
                frameRMS[f] = r
            }
        }

        // 1. Prefer a natural silence pause (>= 140ms) past minChunkSamples
        let pauseFrames = 7 // 140ms
        let quietThreshold: Float = 0.0065
        var quietRun = 0
        for f in minFrame..<frameCount {
            if frameRMS[f] < quietThreshold {
                quietRun += 1
                if quietRun >= pauseFrames {
                    let midFrame = f - (quietRun / 2)
                    return midFrame * frameSize
                }
            } else {
                quietRun = 0
            }
        }

        // 2. If user reached maxChunkSamples without a long pause, split at the quietest dip in the final 2.5s
        guard samples.count >= maxChunkSamples else { return nil }
        let searchStart = max(minFrame, frameCount - (16000 * 5 / 2) / frameSize)
        var bestFrame = searchStart
        var lowestEnergy = Float.greatestFiniteMagnitude
        for f in searchStart..<frameCount {
            let energy = frameRMS[f]
            if energy < lowestEnergy {
                lowestEnergy = energy
                bestFrame = f
            }
        }
        return bestFrame * frameSize
    }

    private func tickMeter() {
        if let startedAt {
            recordingDuration = Date().timeIntervalSince(startedAt)
        }
        let targetBands = bufferStore.consumeBands()
        var smoothed = waveformBars
        for i in 0..<min(smoothed.count, targetBands.count) {
            smoothed[i] = smoothed[i] * 0.35 + targetBands[i] * 0.65
        }
        waveformBars = smoothed

        let ranges: [Range<Int>] = [0..<4, 4..<9, 9..<14, 14..<19, 19..<24]
        fiveBandLevels = ranges.map { range in
            smoothed[range].max() ?? 0.12
        }
    }

    // MARK: - CoreAudio Input Enumeration

    static func availableInputDevices() -> [AudioInputDevice] {
        var devices: [AudioInputDevice] = [
            AudioInputDevice(id: "default", name: "System Default", deviceID: 0)
        ]

        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize
        )
        guard status == noErr, dataSize > 0 else { return devices }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        let readStatus = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &deviceIDs
        )
        guard readStatus == noErr else { return devices }

        for id in deviceIDs {
            guard hasInputChannels(deviceID: id),
                  let name = deviceStringProperty(deviceID: id, selector: kAudioDevicePropertyDeviceNameCFString),
                  let uid = deviceStringProperty(deviceID: id, selector: kAudioDevicePropertyDeviceUID) else {
                continue
            }
            devices.append(AudioInputDevice(id: uid, name: name, deviceID: id))
        }

        return devices
    }

    private static func hasInputChannels(deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr, size > 0 else {
            return false
        }
        let rawPtr = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPtr.deallocate() }
        let bufferList = rawPtr.assumingMemoryBound(to: AudioBufferList.self)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, bufferList) == noErr else {
            return false
        }
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) } > 0
    }

    private static func deviceStringProperty(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfStr: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &cfStr)
        guard status == noErr, let str = cfStr?.takeRetainedValue() else { return nil }
        return str as String
    }
}
