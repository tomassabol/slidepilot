import Foundation

struct Session {
    let slides: [Slide]
    let metrics: Bool
    let transcript: Bool
    let connection = UUID().uuidString
    let mode: String
    private(set) var index: Int
    private(set) var visit = 0
    private(set) var ready = false
    private var suggested = false

    init(deck: Deck, mode: String, metrics: Bool = false, transcript: Bool = false) throws {
        self.transcript = transcript
        self.metrics = metrics
        self.mode = mode
        slides = deck.visible
        guard let i = slides.firstIndex(where: { $0.number == deck.current }) else {
            throw Failure("Select a visible slide before starting.")
        }
        index = i
    }

    var current: Slide { slides[index] }
    var next: Slide? { slides.indices.contains(index + 1) ? slides[index + 1] : nil }

    func owns(_ response: Response) -> Bool {
        response.connection == connection && response.visit == visit
    }

    mutating func enter(_ i: Int) -> Visit {
        index = i
        visit += 1
        ready = false
        suggested = false
        return Visit(
            mode: mode, connection: connection, visit: visit, current: slides[i].context,
            next: next?.context, metrics: metrics, transcript: transcript)
    }

    mutating func accept(_ response: Response, samples: Int) -> Bool {
        guard owns(response) else { return false }
        if response.type == "ready" {
            ready = true
            return false
        }
        guard ready, !suggested, next != nil, response.type == "decision",
            response.action == "advance", let offset = response.offset,
            offset >= 0, offset <= samples, offset >= samples - PCM.sampleRate * 4
        else { return false }
        suggested = true
        return true
    }
}

extension Session {
    func transcriptMessage(_ text: String) -> Transcript {
        Transcript(connection: connection, visit: visit, text: text)
    }

    var pauseMessage: Pause { Pause(connection: connection, visit: visit) }
}
