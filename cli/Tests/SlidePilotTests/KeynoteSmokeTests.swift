import Foundation
import XCTest

@testable import SlidePilot

final class KeynoteSmokeTests: XCTestCase {
    func testDisposableDeck() throws {
        guard ProcessInfo.processInfo.environment["SLIDEPILOT_KEYNOTE_TEST"] == "1" else {
            throw XCTSkip("Opt-in test opens a disposable Keynote presentation.")
        }
        let identifier = try createDeck()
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
        try waitForPlayback(document: identifier, slide: 1)
        let deck = try Keynote.readDeck()
        XCTAssertEqual(deck.id, identifier)
        XCTAssertEqual(deck.visible.map(\.number), [1, 2, 3])
        XCTAssertEqual(
            deck.visible.first?.notes,
            "Each consumer subscribes independently. This decouples producers from consumers.")
        if let file = ProcessInfo.processInfo.environment["SLIDEPILOT_TEST_PCM"] {
            try presentSample(file, document: identifier)
        } else {
            XCTAssertEqual(try Keynote.advance(document: identifier, from: 1, next: 2), .sent)
        }
        try waitForPlayback(document: identifier, slide: 2)
        XCTAssertEqual(try XCTUnwrap(deck.visible.dropFirst().first).notes, "Another test ending for SlidePilot.")
    }

    private func waitForPlayback(document: String, slide: Int) throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        repeat {
            let position = try Keynote.readPosition()
            guard position.id == document else { throw Failure("Disposable deck lost focus.") }
            if position.playing && position.current == slide { return }
            Thread.sleep(forTimeInterval: 0.1)
        } while ContinuousClock.now < deadline
        throw Failure("Timed out waiting for slide \(slide).")
    }

    private func createDeck() throws -> String {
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
        return try script(source)
    }

    private func presentSample(_ file: String, document identifier: String) throws {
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
        let trace = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        child.waitUntilExit()
        print(trace)
        XCTAssertEqual(child.terminationStatus, 0)
        XCTAssertTrue(trace.contains("Automatic advance confirmed · slide 2"))
        XCTAssertFalse(trace.contains("auto disarmed"))
    }

    private func script(_ source: String, args: [String] = []) throws -> String {
        let data = try runProcess(
            "/usr/bin/osascript", arguments: ["-e", source] + args,
            failure: "Keynote fixture failed.")
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
