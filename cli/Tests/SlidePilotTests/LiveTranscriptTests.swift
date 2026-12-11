import XCTest

@testable import SlidePilot

final class LiveTranscriptTests: XCTestCase {
    func testOnlyReadyCurrentVisitCanPrint() throws {
        var live = LiveTranscript()
        for enabled in [false, true] {
            var session = try Session(deck: .demo, mode: "mic", transcript: enabled)
            let visit = session.enter(0)
            let message = Response(
                type: "transcript", connection: session.connection, visit: visit.visit,
                action: nil, offset: 1600, text: "hello\nworld\u{1b}")
            XCTAssertEqual(live.render(message, in: session), "")
            let ready = Response(
                type: "ready", connection: session.connection, visit: visit.visit,
                action: nil, offset: nil)
            _ = session.accept(ready, samples: 0)
            XCTAssertEqual(live.render(message, in: session), enabled ? "Heard  hello world" : "")
            XCTAssertEqual(live.render(message, in: session), enabled ? " hello world" : "")
            XCTAssertEqual(live.endLine(), enabled ? "\n" : "")
            XCTAssertEqual(live.endLine(), "")
            let next = session.enter(1)
            _ = session.accept(
                Response(
                    type: "ready", connection: session.connection, visit: next.visit,
                    action: nil, offset: nil), samples: 1600)
            XCTAssertEqual(live.render(message, in: session), "")
        }
    }

    func testEvidenceAndHold() throws {
        var session = try Session(deck: .demo, mode: "mic", transcript: true)
        let visit = session.enter(0)
        _ = session.accept(
            Response(
                type: "ready", connection: session.connection, visit: visit.visit,
                action: nil, offset: nil), samples: 0)
        var live = LiveTranscript()
        let evidence = CueEvidence(
            reason: "coverage", matches: nil, total: nil, ending: nil,
            coverage: 0.816, terms: ["red", "blue"])
        var hold = Response(
            type: "assessment", connection: session.connection, visit: visit.visit,
            action: nil, offset: 1600, evidence: evidence, approved: false)
        let text = live.render(hold, in: session)
        XCTAssertTrue(text.contains("Hold · Bedrock did not confirm"))
        XCTAssertTrue(text.contains("82% · closing terms “red, blue”"))
        hold.unavailable = true
        XCTAssertTrue(live.render(hold, in: session).contains("Bedrock unavailable"))
        hold.approved = true
        XCTAssertEqual(live.render(hold, in: session), "")
    }
}
