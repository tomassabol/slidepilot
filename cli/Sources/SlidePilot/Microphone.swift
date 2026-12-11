import AVFoundation

final class Microphone {
    private let engine = AVAudioEngine()

    func start(_ emit: @escaping (Data?) -> Void) async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw Failure("Allow microphone access in System Settings → Privacy & Security.")
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
            let pcm = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: 16000,
                channels: 1, interleaved: true),
            let converter = AVAudioConverter(from: format, to: pcm)
        else {
            throw Failure("No compatible default microphone.")
        }
        var pending = Data()
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            let count = ceil(Double(buffer.frameLength) * 16000 / format.sampleRate) + 128
            guard let output = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(count))
            else {
                emit(nil)
                return
            }
            var supplied = false
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, flag in
                if supplied {
                    flag.pointee = .noDataNow
                    return nil
                }
                supplied = true
                flag.pointee = .haveData
                return buffer
            }
            guard status != .error, let bytes = output.audioBufferList.pointee.mBuffers.mData else {
                emit(nil)
                return
            }
            pending.append(bytes.assumingMemoryBound(to: UInt8.self), count: Int(output.frameLength) * 2)
            while pending.count >= 3200 {
                emit(Data(pending.prefix(3200)))
                pending.removeFirst(3200)
            }
        }
        try engine.start()
    }

    func stop() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
    }
}
