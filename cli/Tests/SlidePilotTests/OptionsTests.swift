import XCTest

@testable import SlidePilot

final class OptionsTests: XCTestCase {
    func testTranscriptDoesNotChangePlaybackMode() throws {
        let rehearsal = try Options(["rehearse", "--mic", "--transcript"])
        XCTAssertFalse(rehearsal.auto)
        XCTAssertTrue(rehearsal.transcript)
        let auto = try Options(["present", "--auto", "--no-builds", "--transcript", "--notes", "talk.md"])
        XCTAssertTrue(auto.mic && auto.auto && auto.transcript && auto.keynote)
        XCTAssertFalse(auto.allowTerminal)
        XCTAssertTrue(try Options(["present", "--auto", "--no-builds", "--allow-terminal"]).allowTerminal)
        XCTAssertThrowsError(try Options(["rehearse", "--allow-terminal"]))
        XCTAssertFalse(try Options(["present", "--auto", "--no-builds"]).transcript)
        XCTAssertThrowsError(try Options(["present", "--auto", "--transcript"]))
        XCTAssertThrowsError(try Options(["rehearse", "--auto", "--transcript"]))
    }

    func testOnlyRemoteLiveKeynoteSessionsCanReconnect() throws {
        XCTAssertTrue(try Options(["rehearse", "--remote"]).canReconnect)
        XCTAssertTrue(try Options(["present", "--auto", "--no-builds", "--remote"]).canReconnect)
        XCTAssertFalse(try Options(["rehearse", "--mic"]).canReconnect)
        XCTAssertFalse(try Options(["rehearse", "--remote", "--script", "talk.md"]).canReconnect)
        XCTAssertFalse(try Options(["rehearse", "--remote", "--sample"]).canReconnect)
        XCTAssertFalse(try Options(["rehearse", "--remote", "--pcm", "talk.pcm"]).canReconnect)
        XCTAssertFalse(try Options(["demo", "--remote"]).canReconnect)
    }

    func testConflictingDeckSourcesAreRejected() {
        XCTAssertThrowsError(try Options(["rehearse", "--sample", "--notes", "talk.md"]))
        XCTAssertThrowsError(try Options(["rehearse", "--sample", "--script", "talk.md"]))
        XCTAssertThrowsError(try Options(["inspect", "--script", "a.md", "--notes", "b.md"]))
    }
}
