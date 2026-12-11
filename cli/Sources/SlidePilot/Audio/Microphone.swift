import AVFoundation

final class Microphone {
    private let engine = AVAudioEngine()

    static func requestAccess() async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw Failure("Allow microphone access in System Settings → Privacy & Security.")
        }
    }

    func start(_ emit: @escaping (Data?) -> Void) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
            let pcm = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: Double(PCM.sampleRate),
                channels: 1, interleaved: true),
            let converter = AVAudioConverter(from: format, to: pcm)
        else { throw Failure("No compatible default microphone.") }

        var pending = Data()
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            guard let data = Self.convert(buffer, with: converter) else {
                emit(nil)
                return
            }
            pending.append(data)
            while pending.count >= PCM.frameBytes {
                emit(Data(pending.prefix(PCM.frameBytes)))
                pending.removeFirst(PCM.frameBytes)
            }
        }
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter) -> Data? {
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio) + 128)
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity)
        else { return nil }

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
        guard status != .error, let bytes = output.audioBufferList.pointee.mBuffers.mData else { return nil }
        return Data(bytes: bytes, count: Int(output.frameLength) * PCM.bytesPerSample)
    }

    func stop() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
    }
}
