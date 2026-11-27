import Accelerate
import AVFoundation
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
    private var isCapturing = false
    private let frequencyAnalyzer = FrequencyAnalyzer()
    private var latestBands: [Float] = Array(repeating: 0.06, count: FrequencyAnalyzer.bandCount)

    let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16000,
        channels: 1,
        interleaved: false
    )!

    func beginCapture(reserveCapacity capacity: Int = 16000 * 30) {
        lock.lock()
        samples.removeAll(keepingCapacity: true)
        samples.reserveCapacity(capacity)
        frequencyAnalyzer.reset()
        latestBands = Array(repeating: 0.06, count: FrequencyAnalyzer.bandCount)
        isCapturing = true
        lock.unlock()
    }

    func appendAndAnalyze(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter, inputSampleRate: Double) {
        lock.lock()
        let active = isCapturing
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

    func drainSamples() -> [Float] {
        lock.lock()
        isCapturing = false
        let captured = samples
        samples.removeAll(keepingCapacity: false)
        lock.unlock()
        return captured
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
        samples.removeAll(keepingCapacity: false)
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

    func startRecording(deviceUID: String = "default") throws {
        stopMeterOnly()

        if engine == nil || preparedDeviceUID != deviceUID {
            teardownEngine()
            try buildAndPrepareEngine(deviceUID: deviceUID)
        }

        activeConverter?.reset()
        bufferStore.beginCapture()

        do {
            try engine?.start()
        } catch {
            // Rebuild once if audio hardware route changed while idle
            teardownEngine()
            try buildAndPrepareEngine(deviceUID: deviceUID)
            bufferStore.beginCapture()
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

    func stopRecording() -> (samples: [Float], duration: TimeInterval) {
        let duration = startedAt.map { Date().timeIntervalSince($0) } ?? 0
        stopEngineKeepPrepared()
        return (bufferStore.drainSamples(), duration)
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
        guard !samples.isEmpty else { return samples }

        // Trim leading/trailing dead silence (< 0.0025) while keeping 160ms padding
        let silenceThresh: Float = 0.0025
        let padSamples = 2560 // 160ms @ 16kHz
        var firstSpeech = samples.count
        var lastSpeech = 0
        for (idx, s) in samples.enumerated() {
            if abs(s) > silenceThresh {
                if firstSpeech == samples.count { firstSpeech = idx }
                lastSpeech = idx
            }
        }
        guard firstSpeech < samples.count else {
            return samples
        }

        let startIdx = max(0, firstSpeech - padSamples)
        let endIdx = min(samples.count - 1, lastSpeech + padSamples)
        var trimmed = Array(samples[startIdx...endIdx])

        var peak: Float = 0
        vDSP_maxmgv(trimmed, 1, &peak, vDSP_Length(trimmed.count))

        var rms: Float = 0
        vDSP_rmsqv(trimmed, 1, &rms, vDSP_Length(trimmed.count))

        // Boost quiet microphone speech cleanly toward 0.70 peak (max 12x gain so background noise isn't over-amplified)
        if rms > 0.0012 && peak > 0.005 && peak < 0.65 {
            var gain = min(12.0, 0.70 / peak)
            vDSP_vsmul(trimmed, 1, &gain, &trimmed, 1, vDSP_Length(trimmed.count))
            // Soft-limit any sharp transient spikes
            for i in 0..<trimmed.count {
                if trimmed[i] > 0.95 { trimmed[i] = 0.95 }
                else if trimmed[i] < -0.95 { trimmed[i] = -0.95 }
            }
        }

        return trimmed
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
