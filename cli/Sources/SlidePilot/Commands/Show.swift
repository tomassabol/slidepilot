import Foundation

struct Show {
    let options: Options
    let deck: Deck
    let sample: PCM?
    let stopAfterAdvance: Bool

    init(options: Options) async throws {
        self.options = options
        deck = try options.source.load()
        let required = ProcessInfo.processInfo.environment["SLIDEPILOT_TEST_DOCUMENT"]
        if let required, deck.id != required { throw Failure("Unexpected test document.") }
        if options.mic && options.pcm == nil { try await Microphone.requestAccess() }
        if options.keynote { try await Self.waitForPlayback(document: deck.id) }
        sample = try options.pcm.map(PCM.init(path:))
        stopAfterAdvance = sample != nil && required != nil
    }

    private static func waitForPlayback(document: String) async throws {
        print("Waiting for Keynote playback · start the selected show · Ctrl-C to cancel")
        while true {
            let position = try Keynote.readPosition()
            guard position.id == document else { throw Failure("Active deck changed.") }
            if position.playing { return }
            try await Task.sleep(for: .milliseconds(500))
        }
    }
}
