import XCTest

@testable import SlidePilot

final class EventQueueTests: XCTestCase {
    func testOverflowStopsBeforeDeliveringBufferedCommands() async throws {
        let queue = EventQueue()
        for _ in 0..<100 { queue.yield(.line("/next")) }
        queue.yield(.line("/pause"))
        queue.finish()
        do {
            for try await _ in queue.events {
                XCTFail("Buffered commands must be discarded after overflow")
                return
            }
            XCTFail("Overflow must be reported")
        } catch let error as Failure {
            XCTAssertTrue(error.message.contains("backlog"))
        }
    }
}
