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
                && line.range(of: #"^\*\*\d{1,2}:\d\d"#, options: .regularExpression) == nil && line != "---"
            {
                lines.append(line)
            }
        }
        finish()
        guard let first = slides.first, Set(slides.map(\.number)).count == slides.count else {
            throw Failure("Expected unique slide headings like ## 01 / Introduction.")
        }
        return Deck(id: "script", current: first.number, slides: slides)
    }

    static let demo = Deck(
        id: "demo", current: 1,
        slides: [
            Slide(
                number: 1, title: "Events",
                notes:
                    "Each consumer subscribes independently. This decouples producers from consumers. [advance] Reminder to check time."
            ),
            Slide(
                number: 2, title: "Retries",
                notes: "Retries handle temporary errors. Failed events go to a dead letter queue."),
            Slide(number: 3, title: "Questions", notes: ""),
        ])
}

struct Position: Decodable {
    let id: String
    let current: Int
    let playing: Bool
}

enum Keynote {
    enum AdvanceResult: String {
        case sent, unfocused, moved, stopped, changedDeck, unexpectedNext, timedTransition

        static func parse(_ output: String) throws -> AdvanceResult {
            guard let result = AdvanceResult(rawValue: output.trimmingCharacters(in: .whitespacesAndNewlines))
            else {
                throw Failure("Unknown Keynote response. Check the slide manually.")
            }
            return result
        }
    }

    // The read path only observes Keynote. The separate write path accepts one guarded advance.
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
    static func advance(document: String, from: Int, next: Int, allowTerminal: Bool = false) throws
        -> AdvanceResult
    {
        // Use the expected destination, so a concurrent click cannot advance twice.
        let script = """
            function run(args) {
                \(position)
                function check() {
                    if (!app.playing()) return "stopped"
                    if (String(app.documents[0].id()) !== args[0] || String(doc.id()) !== args[0]) return "changedDeck"
                    if (doc.currentSlide.slideNumber() !== Number(args[1])) return "moved"
                    if (app.frontmost()) return null
                    if (args[3] === "terminal") {
                        ObjC.import("AppKit")
                        const active = $.NSWorkspace.sharedWorkspace.frontmostApplication
                        if (ObjC.unwrap(active.bundleIdentifier) === "com.apple.Terminal") return null
                    }
                    return "unfocused"
                }
                const initial = check()
                if (initial) return initial
                const slides = doc.slides()
                const target = slides.find(s => s.slideNumber() > state.current && !s.skipped())
                if (!target || target.slideNumber() !== Number(args[2])) return "unexpectedNext"
                if (doc.currentSlide.transitionProperties().automaticTransition !== false)
                    return "timedTransition"
                const finalCheck = check()
                if (finalCheck) return finalCheck
                doc.currentSlide = target
                return "sent"
            }
            """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-l", "JavaScript", "-e", script, document, String(from), String(next),
            allowTerminal ? "terminal" : "keynote",
        ]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure("Advance unconfirmed. Use manual controls.") }
        return try AdvanceResult.parse(String(decoding: data, as: UTF8.self))
    }

    static func read<T: Decodable>(_ type: T.Type) throws -> T {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        let script = [position, type == Deck.self ? readSlides : "", "JSON.stringify(state)"].joined(
            separator: "\n")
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
