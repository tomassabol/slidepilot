import Foundation

func demo(_ socket: RuntimeSocket) async throws {
    var session = try Session(deck: .demo, mode: "text")
    for i in session.slides.indices {
        let slide = session.enter(i)
        print("Slide \(i+1) · \(slide.current.title)")
        try await socket.send(slide)
        _ = session.accept(try await socket.receive(), samples: 0)
        guard session.ready else { throw Failure("Runtime did not acknowledge the slide.") }
        guard let next = slide.next else {
            print("Final slide · hold")
            break
        }
        print("  Speech · \(slide.current.text)")
        try await socket.send(session.transcriptMessage(slide.current.text))
        guard session.accept(try await socket.receive(), samples: 0) else { throw Failure("Expected a cue.") }
        print("  → Suggested · \(next.title)  (simulated click)")
    }
}
