#if os(macOS)
import AudioToolbox
import Foundation

/// Incremental MP3 parsing and system decoding. No file or external decoder.
final class MP3Player {
    static var now: TimeInterval { Double(AudioConvertHostTimeToNanos(AudioGetCurrentHostTime())) / 1_000_000_000 }
    private var tap: AudioQueueProcessingTapRef?
    private var tapFormat = AudioStreamBasicDescription()
    private var firstSignalHostSeconds: TimeInterval = 0
    private var measuredFromHostTime = false
    private let measure: Bool
    var firstSignalAt: TimeInterval? { firstSignalHostSeconds == 0 ? nil : firstSignalHostSeconds }
    var signalMeasurement: String { measuredFromHostTime ? "output-host-timestamp" : "render-callback-time" }
    private var parser: AudioFileStreamID?
    private var queue: AudioQueueRef?
    private let condition = NSCondition()
    private var queuedBytes = 0
    private var failure: Error?
    private(set) var startedAt: TimeInterval?
    private(set) var firstPacketAt: TimeInterval?
    private(set) var audioSeconds = 0.0
    private var format = AudioStreamBasicDescription()

    init(measure: Bool = false) throws {
        self.measure = measure
        try check(AudioFileStreamOpen(Unmanaged.passUnretained(self).toOpaque(), { context, stream, property, _ in
            guard property == kAudioFileStreamProperty_DataFormat else { return }
            let player = Unmanaged<MP3Player>.fromOpaque(context).takeUnretainedValue()
            player.configure(stream)
        }, { context, bytes, packets, data, descriptions in
            let player = Unmanaged<MP3Player>.fromOpaque(context).takeUnretainedValue()
            player.enqueue(bytes: bytes, packets: packets, data: data, descriptions: descriptions)
        }, kAudioFileMP3Type, &parser))
    }

    deinit {
        if let parser = parser { AudioFileStreamClose(parser) }
        if let queue = queue { AudioQueueDispose(queue, true) }
    }

    private func check(_ status: OSStatus) throws {
        if status != noErr { throw NSError(domain: "EdgeSpeak.Audio", code: Int(status)) }
    }

    private func configure(_ stream: AudioFileStreamID) {
        guard queue == nil else { return }
        do {
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try check(AudioFileStreamGetProperty(stream, kAudioFileStreamProperty_DataFormat, &size, &format))
            try check(AudioQueueNewOutput(&format, { context, queue, buffer in
                guard let context = context else { return }
                let player = Unmanaged<MP3Player>.fromOpaque(context).takeUnretainedValue()
                let bytes = Int(buffer.pointee.mAudioDataByteSize)
                AudioQueueFreeBuffer(queue, buffer)
                player.condition.lock()
                player.queuedBytes -= bytes
                player.condition.broadcast()
                player.condition.unlock()
            }, Unmanaged.passUnretained(self).toOpaque(), nil, nil, 0, &queue))
            if measure, let queue = queue {
                var maxFrames: UInt32 = 0
                try check(AudioQueueProcessingTapNew(queue, { context, _, frames, timestamp, _, _, buffers in
                    let player = Unmanaged<MP3Player>.fromOpaque(context).takeUnretainedValue()
                    guard player.firstSignalHostSeconds == 0 else { return }
                    let format = player.tapFormat
                    // Observe decoded PCM without altering samples or blocking the render thread.
                    guard format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 else { return }
                    for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                        guard let data = buffer.mData else { continue }
                        let samples = data.assumingMemoryBound(to: Float.self)
                        let count = min(Int(buffer.mDataByteSize)/4, Int(frames)*Int(buffer.mNumberChannels))
                        for i in 0..<count where abs(samples[i]) > 0.0001 {
                            let offset = Double(i / max(1,Int(buffer.mNumberChannels))) / format.mSampleRate
                            let valid = timestamp.pointee.mFlags.contains(.hostTimeValid)
                            let base = valid ? Double(AudioConvertHostTimeToNanos(timestamp.pointee.mHostTime))/1_000_000_000 : MP3Player.now
                            player.firstSignalHostSeconds = base + offset
                            player.measuredFromHostTime = valid
                            return
                        }
                    }
                }, Unmanaged.passUnretained(self).toOpaque(), [.siphon, .postEffects], &maxFrames, &tapFormat, &tap))
            }
        } catch { failure = error }
    }

    private func enqueue(bytes: UInt32, packets: UInt32, data: UnsafeRawPointer,
                         descriptions: UnsafeMutablePointer<AudioStreamPacketDescription>?) {
        guard failure == nil, let queue = queue else { return }
        do {
            // Allow network reception to run ahead of playback. A tiny packet-count cap
            // can stall WebSocket reception for minutes on long utterances.
            condition.lock()
            let deadline = Date().addingTimeInterval(30)
            while queuedBytes + Int(bytes) > 16 * 1024 * 1024 {
                if !condition.wait(until: deadline) {
                    condition.unlock()
                    throw NSError(domain: "EdgeSpeak.Audio", code: -2,
                        userInfo: [NSLocalizedDescriptionKey: "Audio output stalled"])
                }
            }
            condition.unlock()
            var buffer: AudioQueueBufferRef?
            try check(AudioQueueAllocateBufferWithPacketDescriptions(queue, bytes, packets, &buffer))
            guard let buffer = buffer else { throw NSError(domain: "EdgeSpeak.Audio", code: -1) }
            buffer.pointee.mAudioDataByteSize = bytes
            memcpy(buffer.pointee.mAudioData, data, Int(bytes))
            if let descriptions = descriptions, let target = buffer.pointee.mPacketDescriptions {
                buffer.pointee.mPacketDescriptionCount = packets
                target.update(from: descriptions, count: Int(packets))
            }
            condition.lock(); queuedBytes += Int(bytes); condition.unlock()
            let status = AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
            if status != noErr {
                condition.lock(); queuedBytes -= Int(bytes); condition.unlock()
                AudioQueueFreeBuffer(queue, buffer)
                try check(status)
            }
            if firstPacketAt == nil { firstPacketAt = Self.now }
            if descriptions != nil {
                for i in 0..<Int(packets) {
                    let frames = descriptions![i].mVariableFramesInPacket
                    audioSeconds += Double(frames == 0 ? format.mFramesPerPacket : frames) / format.mSampleRate
                }
            } else {
                audioSeconds += Double(packets * format.mFramesPerPacket) / format.mSampleRate
            }
            if startedAt == nil {
                try check(AudioQueueStart(queue, nil))
                startedAt = Self.now
            }
        } catch { failure = error }
    }

    func append(_ data: Data) throws {
        guard let parser = parser else { throw NSError(domain: "EdgeSpeak.Audio", code: -1) }
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            try check(AudioFileStreamParseBytes(parser, UInt32(bytes.count), base, []))
        }
        if let failure = failure { throw failure }
    }

    func stop() {
        if let queue = queue { AudioQueueStop(queue, true) }
    }

    func finish() throws {
        if let failure = failure { throw failure }
        guard let queue = queue, startedAt != nil else { throw NSError(domain: "EdgeSpeak.Audio", code: -1,
            userInfo: [NSLocalizedDescriptionKey: "No playable MP3 packets received"]) }
        // AudioQueueStart is asynchronous. Buffers may be consumed for priming while
        // IsRunning is still zero, so buffer return alone cannot establish output startup.
        let startupDeadline = Self.now + 10
        while true {
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            try check(AudioQueueGetProperty(queue, kAudioQueueProperty_IsRunning, &running, &size))
            if running != 0 { break }
            if Self.now > startupDeadline { throw NSError(domain: "EdgeSpeak.Audio", code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Audio output did not start"]) }
            Thread.sleep(forTimeInterval: 0.005)
        }
        // Buffer callbacks establish that playback has consumed the queued packets.
        // Calling Stop(false) immediately after Start can otherwise race device startup
        // (IsRunning may still be zero), truncating short, quickly received utterances.
        condition.lock()
        let drainDeadline = Date().addingTimeInterval(audioSeconds + 10)
        while queuedBytes > 0 {
            if !condition.wait(until: drainDeadline) {
                condition.unlock()
                throw NSError(domain: "EdgeSpeak.Audio", code: -2,
                    userInfo: [NSLocalizedDescriptionKey: "Audio buffers did not drain"])
            }
        }
        condition.unlock()
        // Buffer return can precede the last hardware samples; drain the output queue too.
        try check(AudioQueueStop(queue, false))
        let deadline = Self.now + 10
        while true {
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            try check(AudioQueueGetProperty(queue, kAudioQueueProperty_IsRunning, &running, &size))
            if running == 0 { break }
            if Self.now > deadline { throw NSError(domain: "EdgeSpeak.Audio", code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Playback did not finish in time"]) }
            Thread.sleep(forTimeInterval: 0.01)
        }
    }
}
#endif
