import Foundation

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

    private static let position = """
        const app = Application("Keynote")
        if (!app.running() || !app.documents.length) throw Error("Open a Keynote deck first.")
        const doc = app.documents[0]
        const state = {id: String(doc.id()), current: doc.currentSlide.slideNumber(), playing: app.playing()}
        """
    private static let readSlides = """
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
        let arguments = [document, String(from), String(next), allowTerminal ? "terminal" : "keynote"]
        let data = try runProcess(
            "/usr/bin/osascript", arguments: ["-l", "JavaScript", "-e", script] + arguments,
            failure: "Advance unconfirmed. Use manual controls.")
        return try AdvanceResult.parse(String(decoding: data, as: UTF8.self))
    }

    static func readPosition() throws -> Position {
        try read(position)
    }

    static func readDeck() throws -> Deck {
        try read(position + "\n" + readSlides)
    }

    private static func read<T: Decodable>(_ script: String) throws -> T {
        let data = try runProcess(
            "/usr/bin/osascript", arguments: ["-l", "JavaScript", "-e", script + "\nJSON.stringify(state)"],
            failure: "Could not read Keynote. Check the open deck and macOS Automation permission.")
        return try JSONDecoder().decode(T.self, from: data)
    }
}
