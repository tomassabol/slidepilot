import Foundation

struct Slide: Codable, Equatable {
    let number: Int
    let title: String
    let notes: String
    var body = ""
    var skipped = false

    var context: Context {
        let marker = notes.range(of: "[advance]", options: .caseInsensitive)
        let spoken = String(notes[..<(marker?.lowerBound ?? notes.endIndex)])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let content = spoken.isEmpty && marker == nil ? body : spoken
        return Context(
            number: number, title: String(title.prefix(120)),
            text: String(content.suffix(3000)), marked: marker != nil)
    }
}

struct Context: Codable {
    let number: Int
    let title: String
    let text: String
    let marked: Bool
}

struct Deck: Decodable {
    let id: String
    let current: Int
    let slides: [Slide]
    var visible: [Slide] { slides.filter { !$0.skipped } }

    func overlay(_ script: Deck) throws -> Deck {
        guard visible.map(\.number) == script.visible.map(\.number) else {
            throw Failure("Notes must match the visible Keynote slide numbers in order.")
        }
        let byNumber = Dictionary(uniqueKeysWithValues: script.visible.map { ($0.number, $0) })
        let combined = slides.map { slide -> Slide in
            guard !slide.skipped, let extra = byNumber[slide.number] else { return slide }
            return Slide(
                number: slide.number, title: slide.title.isEmpty ? extra.title : slide.title,
                notes: extra.notes.isEmpty ? slide.notes : extra.notes, body: slide.body)
        }
        return Deck(id: id, current: current, slides: combined)
    }
}
