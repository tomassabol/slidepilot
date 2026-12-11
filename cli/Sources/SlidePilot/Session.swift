import Foundation

struct Visit: Encodable {
    let type = "slide"
    let version = 1
    let mode: String
    let connection: String
    let visit: Int
    let current: Context
    let next: Context?
    let metrics: Bool
    let transcript: Bool
}

struct Response: Decodable {
    let type: String
    let connection: String
    let visit: Int
    let action: String?
    let offset: Int?
    var text: String? = nil
    var evidence: CueEvidence? = nil
    var unavailable: Bool? = nil
    var approved: Bool? = nil
    var latencyMs: Int? = nil
    var inputTokens: Int? = nil
    var outputTokens: Int? = nil
}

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

    mutating func enter(_ i: Int) -> Visit {
        index = i
        visit += 1
        ready = false
        suggested = false
        return Visit(
            mode: mode, connection: connection, visit: visit, current: slides[i].context,
            next: i + 1 < slides.count ? slides[i + 1].context : nil, metrics: metrics, transcript: transcript)
    }

    mutating func accept(_ response: Response, samples: Int) -> Bool {
        guard response.connection == connection, response.visit == visit else { return false }
        if response.type == "ready" {
            ready = true
            return false
        }
        guard ready, !suggested, index + 1 < slides.count, response.type == "decision",
            response.action == "advance", let offset = response.offset,
            offset >= 0, offset <= samples, offset >= samples - 16000 * 4
        else { return false }
        suggested = true
        return true
    }
}
