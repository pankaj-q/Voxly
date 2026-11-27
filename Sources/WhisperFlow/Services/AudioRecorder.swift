import AVFoundation
import CoreAudio
import Foundation
import Observation

private final class AudioSampleBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var latestLevel: Float = 0

    let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16000,
        channels: 1,
        interleaved: false
    )!

    func reset(reserveCapacity capacity: Int = 16000 * 30) {
        lock.lock()
        samples.removeAll(keepingCapacity: true)
        samples.reserveCapacity(capacity)
        latestLevel = 0
        lock.unlock()
    }

    func appendAndMeasure(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter, inputSampleRate: Double) {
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

        var sumSquares: Float = 0
        for i in 0..<count {
            let s = channelData[i]
            sumSquares += s * s
        }
        let rms = sqrt(sumSquares / Float(count))
        let normalized = min(1.0, max(0.05, rms * 14.0))

        let chunk = UnsafeBufferPointer(start: channelData, count: count)
        lock.lock()
        samples.append(contentsOf: chunk)
        latestLevel = max(latestLevel * 0.45, normalized)
        lock.unlock()
    }

    func consumeLevel() -> Float {
        lock.lock()
        let level = latestLevel
        latestLevel *= 0.72
        lock.unlock()
        return level
    }

    func drainSamples() -> [Float] {
        lock.lock()
        let captured = samples
        samples.removeAll(keepingCapacity: false)
        lock.unlock()
        return captured
    }

    func clear() {
        lock.lock()
        samples.removeAll(keepingCapacity: false)
        latestLevel = 0
        lock.unlock()
    }
}

@MainActor
@Observable
final class AudioRecorder {
    private(set) var isRecording = false
    private(set) var waveformBars: [Float] = Array(repeating: 0.08, count: 20)
    private(set) var recordingDuration: TimeInterval = 0

    private var engine: AVAudioEngine?
    private let bufferStore = AudioSampleBuffer()
    private var startedAt: Date?
    private var meterTimer: Timer?

    func startRecording(deviceUID: String = "default") throws {
        stopInternal()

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
                domain: "WhisperFlow.AudioRecorder",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "No active microphone input format available."]
            )
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: bufferStore.targetFormat) else {
            throw NSError(
                domain: "WhisperFlow.AudioRecorder",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Could not initialize audio format converter."]
            )
        }

        bufferStore.reset()

        let store = bufferStore
        let sampleRate = inputFormat.sampleRate
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, _ in
            store.appendAndMeasure(buffer, converter: converter, inputSampleRate: sampleRate)
        }

        newEngine.prepare()
        try newEngine.start()

        engine = newEngine
        startedAt = Date()
        recordingDuration = 0
        isRecording = true
        waveformBars = Array(repeating: 0.1, count: 20)

        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickMeter()
            }
        }
    }

    func stopRecording() -> (samples: [Float], duration: TimeInterval) {
        let duration = startedAt.map { Date().timeIntervalSince($0) } ?? 0
        stopInternal()
        return (bufferStore.drainSamples(), duration)
    }

    func cancelRecording() {
        stopInternal()
        bufferStore.clear()
    }

    private func stopInternal() {
        meterTimer?.invalidate()
        meterTimer = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        isRecording = false
        startedAt = nil
        waveformBars = Array(repeating: 0.08, count: 20)
    }

    private func tickMeter() {
        if let startedAt {
            recordingDuration = Date().timeIntervalSince(startedAt)
        }
        let level = bufferStore.consumeLevel()

        var next = waveformBars
        next.removeFirst()
        let jitter = Float.random(in: 0.85...1.15)
        next.append(min(1.0, max(0.08, level * jitter)))
        waveformBars = next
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
