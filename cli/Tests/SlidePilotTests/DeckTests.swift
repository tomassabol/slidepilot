import XCTest

@testable import SlidePilot

final class DeckTests: XCTestCase {
    func testStageDirectionsAndMarker() throws {
        let deck = try Deck.script(
            """
            ## 01 / Opening
            **00:00 to 00:45** · Unspoken title
            > Wait for applause.
            **Extra.** Optional words.
            A final thought. [advance] Reminder
            ## 02 / Questions
            Thank you.
            ## Rehearsal and discussion
            Discussion notes.
            """)
        XCTAssertEqual(deck.visible.count, 2)
        XCTAssertEqual(deck.visible[0].context.text, "A final thought.")
        XCTAssertTrue(deck.visible[0].context.marked)
        XCTAssertEqual(deck.visible[1].context.text, "Thank you.")
        XCTAssertThrowsError(try Deck.script("No slide headings"))
    }

    func testMarkdownOverlayPreservesLiveIdentityAndRejectsMismatches() throws {
        let script = try Deck.script(
            "## 01 / One\nOpening notes.\n## 02 / Two\nSecond notes.\n## 03 / End\nQuestions.")
        let deck = try Deck.demo.overlay(script)
        XCTAssertEqual(deck.id, Deck.demo.id)
        XCTAssertEqual(deck.visible[1].notes, "Second notes.")
        XCTAssertThrowsError(try deck.overlay(Deck.script("## 02 / Wrong\nText")))
    }

    func testHiddenSlideAndFallback() throws {
        let deck = Deck(
            id: "deck", current: 1,
            slides: [
                Slide(number: 1, title: "", notes: "", body: "Visible text"),
                Slide(number: 2, title: "", notes: "Skipped", skipped: true),
                Slide(number: 3, title: "Closing", notes: ""),
            ])
        var state = try Session(deck: deck, mode: "text")
        let first = state.enter(0)
        XCTAssertEqual(first.current.text, "Visible text")
        XCTAssertEqual(first.next?.number, 3)
    }
}
