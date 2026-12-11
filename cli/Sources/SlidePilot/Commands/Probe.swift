import Foundation

func probe(_ socket: RuntimeSocket, pcm: String?) async throws {
    guard let pcm else { throw Failure("Use probe --pcm FILE with 16 kHz mono signed PCM.") }
    let audio = try PCM(path: pcm)
    var session = try Session(deck: .demo, mode: "mic")
    try await socket.send(session.enter(0))
    _ = session.accept(try await socket.receive(), samples: 0)
    guard session.ready else { throw Failure("Runtime did not acknowledge the probe.") }
    print("Audio stream ready · sending sample")
    let started = ProcessInfo.processInfo.systemUptime
    let reader = Task {
        let response = try await socket.receive()
        return (response, ProcessInfo.processInfo.systemUptime - started)
    }
    defer { reader.cancel() }
    try await audio.play { try await socket.sendAudio($0) }
    let timer = Task {
        try await Task.sleep(for: .seconds(5))
        socket.close(reason: "No decision for sample within deadline.")
    }
    defer { timer.cancel() }
    let (response, elapsed) = try await reader.value
    let sent = audio.samplesSent(after: elapsed)
    guard session.accept(response, samples: sent)
    else { throw Failure("Unexpected probe response.") }
    print("PASS · Transcribe and Bedrock returned an advance cue for the sample.")
}
