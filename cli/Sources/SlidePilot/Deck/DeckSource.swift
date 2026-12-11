import Foundation

enum DeckSource {
    case sample
    case script(String)
    case keynote(notes: String?)

    func load() throws -> Deck {
        switch self {
        case .sample: return .demo
        case .script(let path): return try Self.readScript(path)
        case .keynote(let notes):
            let deck = try Keynote.readDeck()
            guard let notes else { return deck }
            return try deck.overlay(Self.readScript(notes))
        }
    }

    private static func readScript(_ path: String) throws -> Deck {
        try Deck.script(String(contentsOfFile: path, encoding: .utf8))
    }
}
