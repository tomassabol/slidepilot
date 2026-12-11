import Foundation

struct Playback {
    enum Result {
        case unfocused, stopped
        case moved(Int)
        case confirmed(Int)
    }

    private let document: String
    private let allowTerminal: Bool
    private let slides: [Slide]
    private(set) var lastRead = 0.0
    var control = AutoControl()
    var focusTarget: String { allowTerminal ? "Keynote or Terminal" : "Keynote" }

    init(document: String, slides: [Slide], allowTerminal: Bool) {
        self.document = document
        self.slides = slides
        self.allowTerminal = allowTerminal
    }

    func visibleIndex(_ position: Position) throws -> Int {
        guard position.id == document, position.playing,
            let index = slides.firstIndex(where: { $0.number == position.current })
        else {
            throw Failure("Keynote playback stopped or the active deck changed. Start the show and reconnect.")
        }
        return index
    }

    mutating func currentIndex() throws -> Int {
        let index = try visibleIndex(Keynote.readPosition())
        lastRead = ProcessInfo.processInfo.systemUptime
        return index
    }

    mutating func advance(from: Int, next: Int) async throws -> Result {
        let result = try Keynote.advance(document: document, from: from, next: next, allowTerminal: allowTerminal)
        switch result {
        case .unfocused:
            control.cancelRequest()
            return .unfocused
        case .moved:
            control.disarm()
            return .moved(try currentIndex())
        case .stopped: return .stopped
        case .changedDeck: throw Failure("Active Keynote deck changed. Automatic mode stopped.")
        case .unexpectedNext:
            throw Failure("The next visible slide changed. Check the deck before restarting.")
        case .timedTransition:
            throw Failure("Automatic or unknown slide transition. Use manual controls.")
        case .sent:
            // Never retry. An ambiguous transition ends the session.
            try await Task.sleep(for: .milliseconds(500))
            let index = try currentIndex()
            guard slides[index].number == next else {
                throw Failure("Keynote did not confirm the expected slide. Automatic mode stopped.")
            }
            return .confirmed(index)
        }
    }
}
