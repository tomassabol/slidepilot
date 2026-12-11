import XCTest

@testable import SlidePilot

final class ControlTests: XCTestCase {
    func testNoWriteOnFocusLossAllowsOnlyFreshCue() throws {
        var gate = AutoControl()
        gate.arm(now: 0)
        XCTAssertTrue(gate.request(next: 2, audioLag: 0, now: 3))
        XCTAssertEqual(try Keynote.AdvanceResult.parse("unfocused\n"), .unfocused)
        gate.cancelRequest()
        XCTAssertNil(gate.pending)
        XCTAssertTrue(gate.armed)
        var session = try Session(deck: .demo, mode: "mic")
        let previous = session.enter(0)
        let fresh = session.enter(0)
        _ = session.accept(
            Response(
                type: "ready", connection: session.connection, visit: fresh.visit,
                action: nil, offset: nil), samples: 100)
        XCTAssertFalse(
            session.accept(
                Response(
                    type: "decision", connection: session.connection,
                    visit: previous.visit, action: "advance", offset: 100), samples: 100))
        XCTAssertTrue(
            session.accept(
                Response(
                    type: "decision", connection: session.connection,
                    visit: fresh.visit, action: "advance", offset: 200), samples: 200))
        XCTAssertTrue(gate.request(next: 2, audioLag: 0, now: 5))
        XCTAssertEqual(try Keynote.AdvanceResult.parse("sent\n"), .sent)
        XCTAssertThrowsError(try Keynote.AdvanceResult.parse(""))
    }

    func testAutoRequiresFreshUniqueCommandAndExpectedReadback() {
        var gate = AutoControl()
        XCTAssertFalse(gate.request(next: 2, audioLag: 0, now: 3))
        gate.arm(now: 0)
        XCTAssertFalse(gate.request(next: 2, audioLag: 0, now: 1))
        XCTAssertFalse(gate.request(next: 2, audioLag: 32001, now: 3))
        XCTAssertFalse(gate.request(next: nil, audioLag: 0, now: 3))
        XCTAssertTrue(gate.request(next: 2, audioLag: 0, now: 3))
        XCTAssertFalse(gate.request(next: 2, audioLag: 0, now: 4))
        gate.observe(2, now: 4)
        XCTAssertTrue(gate.armed)
        gate.observe(3, now: 6)
        XCTAssertFalse(gate.armed)
        gate.arm(now: 8)
        XCTAssertTrue(gate.request(next: 4, audioLag: 0, now: 12))
        gate.observe(5, now: 13)
        XCTAssertFalse(gate.armed)
    }
}
