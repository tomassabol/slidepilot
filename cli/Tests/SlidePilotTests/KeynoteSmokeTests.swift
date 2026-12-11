import Foundation
import XCTest

@testable import SlidePilot

final class KeynoteSmokeTests: XCTestCase {
    func testDisposableDeck() throws {
        guard ProcessInfo.processInfo.environment["SLIDEPILOT_KEYNOTE_TEST"] == "1" else {
            throw XCTSkip("Opt-in test opens a disposable Keynote presentation.")
        }
        let source = """
            tell application "Keynote"
                if playing then error "An existing show is playing."
                set d to make new document with properties {document theme:theme 1}
                try
                    tell d
                        repeat 3 times
                            make new slide at end of slides
                        end repeat
                        set skipped of slide 2 to true
                        set presenter notes of slide 1 to "Each consumer subscribes independently. This decouples producers from consumers."
                        set presenter notes of slide 3 to "Another test ending for SlidePilot."
                        set current slide to slide 1
                    end tell
                    activate
                    start d from slide 1 of d
                    return id of d
                on error messageText
                    close d saving no
                    error messageText
                end try
            end tell
            """
        let identifier = try script(source)
        defer {
            _ = try? script(
                """
                on run args
                    tell application "Keynote"
                        set d to first document whose id is (item 1 of args)
                        if playing and (id of front document) is (item 1 of args) then stop d
                        close d saving no
                    end tell
                end run
                """, args: [identifier])
        }
        Thread.sleep(forTimeInterval: 1.5)
        let deck = try Keynote.read(Deck.self)
        XCTAssertEqual(deck.id, identifier)
        XCTAssertEqual(deck.visible.map(\.number), [1, 2, 3])
        XCTAssertEqual(
            deck.visible.first?.notes,
            "Each consumer subscribes independently. This decouples producers from consumers.")
        XCTAssertTrue(try Keynote.read(Position.self).playing)
        if let file = ProcessInfo.processInfo.environment["SLIDEPILOT_TEST_PCM"] {
            let child = Process()
            let binary = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("../../.build/debug/slidepilot").standardizedFileURL
            child.executableURL = binary
            child.environment = ProcessInfo.processInfo.environment.merging([
                "SLIDEPILOT_TEST_DOCUMENT": identifier
            ]) { _, b in b }
            child.arguments = ["present", "--auto", "--no-builds", "--remote", "--pcm", file]
            let output = Pipe()
            child.standardOutput = output
            try child.run()
            child.waitUntilExit()
            let trace = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            print(trace)
            XCTAssertEqual(child.terminationStatus, 0)
            XCTAssertTrue(trace.contains("Automatic advance confirmed · slide 2"))
            XCTAssertFalse(trace.contains("auto disarmed"))
        } else {
            XCTAssertEqual(try Keynote.advance(document: identifier, from: 1, next: 2), .sent)
        }
        Thread.sleep(forTimeInterval: 0.5)
        let position = try Keynote.read(Position.self)
        XCTAssertEqual(position.current, 2)
        XCTAssertTrue(position.playing)
        XCTAssertEqual(deck.visible[1].notes, "Another test ending for SlidePilot.")
    }

    private func script(_ source: String, args: [String] = []) throws -> String {
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", source] + args
        task.standardOutput = pipe
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw Failure("Keynote fixture failed.") }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
