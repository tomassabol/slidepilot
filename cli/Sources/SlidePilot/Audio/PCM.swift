import Foundation

struct PCM {
    static let sampleRate = 16_000
    static let bytesPerSample = MemoryLayout<Int16>.size
    static let framesPerSecond = 10
    static let samplesPerFrame = sampleRate / framesPerSecond
    static let frameBytes = samplesPerFrame * bytesPerSample
    private let audio: Data

    init(path: String) throws {
        audio = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
        let bytesPerSecond = Self.sampleRate * Self.bytesPerSample
        guard (bytesPerSecond...30 * bytesPerSecond).contains(audio.count),
            audio.count.isMultiple(of: Self.bytesPerSample)
        else { throw Failure("Expected 1–30 seconds of raw audio.") }
    }

    func samplesSent(after seconds: Double) -> Int {
        let frames = (audio.count + Self.frameBytes - 1) / Self.frameBytes
        let sent = Int(seconds * Double(Self.framesPerSecond)) + 1
        return min(frames, sent) * Self.samplesPerFrame
    }

    func play(sendChunk: (Data) async throws -> Void) async throws {
        let start = ContinuousClock.now
        let size = Self.frameBytes
        for offset in stride(from: 0, to: audio.count, by: size) {
            try Task.checkCancellation()
            var chunk = audio.subdata(in: offset..<min(offset + size, audio.count))
            chunk.append(Data(count: size - chunk.count))
            try await sendChunk(chunk)
            let elapsed = (offset / size + 1) * 1000 / Self.framesPerSecond
            try await Task.sleep(until: start.advanced(by: .milliseconds(elapsed)), clock: .continuous)
        }
    }
}
