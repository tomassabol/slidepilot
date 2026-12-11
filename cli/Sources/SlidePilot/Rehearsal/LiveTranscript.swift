import Foundation

// Keep control codes and embedded line breaks out of terminal output.
func terminalText(_ value: String) -> String {
    let scalarText = value.unicodeScalars.map { scalar in
        CharacterSet.controlCharacters.contains(scalar) ? " " : String(scalar)
    }.joined()
    return scalarText.split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

extension CueEvidence {
    func explanation(marked: Bool) -> String? {
        switch reason {
        case "closing_words":
            guard let matches, let total, let ending else { return nil }
            let source = marked ? "words before [advance]" : "closing words"
            return "Matched \(matches) of \(total) \(source) in order · “\(terminalText(ending))”"
        case "coverage":
            guard let coverage, let terms, (0...1).contains(coverage) else { return nil }
            let keywords = terms.map(terminalText).joined(separator: ", ")
            return "Weighted note coverage \(Int((coverage * 100).rounded()))% · closing terms “\(keywords)”"
        default: return nil
        }
    }
}

// Retain only the line length so speech does not accumulate in memory.
struct LiveTranscript {
    private var length = 0

    mutating func endLine() -> String {
        guard length > 0 else { return "" }
        length = 0
        return "\n"
    }

    mutating func render(_ message: Response, in session: Session) -> String {
        guard session.transcript, session.ready, session.owns(message)
        else { return "" }
        if message.type == "transcript", let text = message.text {
            let fragment = terminalText(text)
            guard !fragment.isEmpty else { return "" }
            var output = ""
            for word in fragment.split(separator: " ") {
                if length + word.count + 1 > 64 { output += endLine() }
                output += length == 0 ? "Heard  " : " "
                output += word
                length += word.count + 1
            }
            return output
        }
        guard message.type == "assessment", message.approved == false else { return "" }
        let status = message.unavailable == true ? "Bedrock unavailable" : "Bedrock did not confirm the ending"
        let detail = message.evidence?.explanation(marked: session.current.context.marked)
        return endLine() + "Hold · \(status)\n" + (detail.map { "  \($0)\n" } ?? "")
    }
}
