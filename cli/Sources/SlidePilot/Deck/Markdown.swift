import Foundation

extension Deck {
    static func script(_ source: String) throws -> Deck {
        var slides = [Slide]()
        var heading: (Int, String)?
        var lines = [String]()
        func finish() {
            if let (n, title) = heading {
                slides.append(Slide(number: n, title: title, notes: lines.joined(separator: "\n")))
            }
            lines.removeAll()
        }
        for raw in source.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") {
                finish()
                heading = parseHeading(line)
            } else if heading != nil && isSpokenLine(line) {
                lines.append(line)
            }
        }
        finish()
        guard let first = slides.first, Set(slides.map(\.number)).count == slides.count else {
            throw Failure("Expected unique slide headings like ## 01 / Introduction.")
        }
        return Deck(id: "script", current: first.number, slides: slides)
    }

    private static func parseHeading(_ line: String) -> (Int, String)? {
        let parts = line.dropFirst(3).split(separator: "/", maxSplits: 1)
        guard parts.count == 2, let number = Int(parts[0].trimmingCharacters(in: .whitespaces)) else {
            return nil
        }
        return (number, parts[1].trimmingCharacters(in: .whitespaces))
    }

    private static func isSpokenLine(_ line: String) -> Bool {
        guard !line.isEmpty, line != "---", !line.hasPrefix(">"),
            !line.hasPrefix("#"), !line.hasPrefix("**Extra")
        else { return false }
        return line.range(of: #"^\*\*\d{1,2}:\d\d"#, options: .regularExpression) == nil
    }
}
