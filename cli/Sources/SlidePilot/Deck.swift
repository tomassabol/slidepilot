import Foundation

struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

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
        return Context(number: number, title: String(title.prefix(120)),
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

    // The local rehearsal script uses numbered H2 headings and quoted stage directions.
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
                let parts = line.dropFirst(3).split(separator: "/", maxSplits: 1)
                guard parts.count == 2, let n = Int(parts[0].trimmingCharacters(in: .whitespaces)) else {
                    heading = nil
                    continue
                }
                heading = (n, parts[1].trimmingCharacters(in: .whitespaces))
            } else if heading != nil && !line.isEmpty && !line.hasPrefix(">")
                        && !line.hasPrefix("#") && !line.hasPrefix("**Extra")
                        && line.range(of: #"^\*\*\d{1,2}:\d\d"#, options: .regularExpression) == nil && line != "---" {
                lines.append(line)
            }
        }
        finish()
        guard let first = slides.first, Set(slides.map(\.number)).count == slides.count else {
            throw Failure("Expected unique slide headings like ## 01 / Introduction.")
        }
        return Deck(id: "script", current: first.number, slides: slides)
    }

    static let demo = Deck(id: "demo", current: 1, slides: [
        Slide(number: 1, title: "Events", notes: "Each consumer subscribes independently. This decouples producers from consumers. [advance] Reminder to check time."),
        Slide(number: 2, title: "Retries", notes: "Retries handle temporary errors. Failed events go to a dead letter queue."),
        Slide(number: 3, title: "Questions", notes: "")
    ])
}

struct Position: Decodable {
    let id: String
    let current: Int
    let playing: Bool
}

enum Keynote {
    // All Apple Events are reads. No slide content is interpolated into the script.
    static let position = """
    const app = Application("Keynote")
    if (!app.running() || !app.documents.length) throw Error("Open a Keynote deck first.")
    const doc = app.documents[0]
    const state = {id: String(doc.id()), current: doc.currentSlide.slideNumber(), playing: app.playing()}
    """
    static let readSlides = """
    function text(read) {
        try { return String(read() || "") } catch (_) { return "" }
    }
    state.slides = doc.slides().map(s => ({
        number: s.slideNumber(), skipped: s.skipped(),
        title: text(() => s.defaultTitleItem.objectText()),
        body: text(() => s.defaultBodyItem.objectText()),
        notes: text(() => s.presenterNotes())
    }))
    """
    static func read<T: Decodable>(_ type: T.Type) throws -> T {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        let script = [position, type == Deck.self ? readSlides : "", "JSON.stringify(state)"].joined(separator: "\n")
        process.arguments = ["-l", "JavaScript", "-e", script]
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Failure("Could not read Keynote. Check the open deck and macOS Automation permission.")
        }
        return try JSONDecoder().decode(type, from: data)
    }
}
