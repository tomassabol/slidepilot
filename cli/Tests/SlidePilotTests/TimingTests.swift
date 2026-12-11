import XCTest

@testable import SlidePilot

final class TimingTests: XCTestCase {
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
}
