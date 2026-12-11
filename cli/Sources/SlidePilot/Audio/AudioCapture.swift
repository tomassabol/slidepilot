import Foundation

final class AudioCapture {
    private let sample: PCM?
    private var playback: Task<Void, Never>?
    private var microphone: Microphone?
    private var generation = 0
    private(set) var samples = 0

    init(sample: PCM?) {
        self.sample = sample
    }

    func start(queue: EventQueue) throws {
        guard microphone == nil && playback == nil else { return }
        let source = generation
        if let sample {
            playback = Task {
                do {
                    try await sample.play { queue.yield(.audio($0, source)) }
                    try await Task.sleep(for: .seconds(2))
                    queue.yield(.stop)
                } catch is CancellationError {
                    // Pausing cancels the sample without ending the session.
                } catch { queue.finish(throwing: error) }
            }
        } else {
            let input = Microphone()
            try input.start { data in
                guard let data else {
                    queue.finish(throwing: Failure("Audio conversion failed."))
                    return
                }
                queue.yield(.audio(data, source))
            }
            microphone = input
        }
    }

    func send(_ data: Data, source: Int, to socket: RuntimeSocket) async throws {
        guard source == generation else { return }
        try await socket.sendAudio(data)
        samples += data.count / PCM.bytesPerSample
    }

    func stop() {
        generation += 1
        playback?.cancel()
        playback = nil
        microphone?.stop()
        microphone = nil
    }
}
