import XCTest

@testable import SlidePilot

final class ControlTests: XCTestCase {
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

    func testTimingUsesFirstCueAndExcludesBackwardsNavigation() {
        var report = Timing()
        report.cue(at: 3)
        report.cue(at: 4)
        report.change(at: 4.25, eligible: true)
        report.change(at: 8, eligible: false)
        report.change(at: 9, eligible: true)
        XCTAssertEqual(report.offsets, [-1.25])
        XCTAssertEqual(report.excluded, 1)
        XCTAssertEqual(report.missed, 1)
        XCTAssertTrue(report.summary.contains("1/2"))
    }

    func testLateAssessmentScoresOnlyOnePriorVisit() {
        var report = Timing()
        report.change(at: 10, eligible: true, visit: 3)
        let event = Response(
            type: "assessment", connection: "x", visit: 3, action: nil, offset: nil,
            approved: true, latencyMs: 2000, inputTokens: 25, outputTokens: 2)
        report.record(event, at: 12)
        report.record(event, at: 13)
        XCTAssertEqual(report.late, 1)
        XCTAssertEqual(report.offsets, [2])
        XCTAssertEqual(report.missed, 0)
        report.change(at: 14, eligible: true, visit: 4)
        report.record(event, at: 15)
        XCTAssertEqual(report.missed, 1)
    }

    func testRemoteRequestCannotSendCredentialsToCustomHost() throws {
        let mock = Credentials(AccessKeyId: "example", SecretAccessKey: "test", SessionToken: "mock")
        let arn = "arn:aws:bedrock-agentcore:eu-west-1:123456789012:runtime/SlidePilot-test"
        let request = try Transport.signed(arn, credentials: mock, date: Date(), session: UUID().uuidString)
        XCTAssertEqual(request.url?.host, "bedrock-agentcore.eu-west-1.amazonaws.com")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-amz-security-token"), "mock")
        XCTAssertThrowsError(try Transport.region(arn + "?redirect=elsewhere"))
    }
}
