import XCTest

@testable import SlidePilot

final class SessionTests: XCTestCase {
    func testDuplicateOldOutOfOrderAndRevisit() throws {
        var state = try Session(deck: .demo, mode: "mic")
        func message(_ slide: Visit, _ type: String = "decision", offset: Int = 0) -> Response {
            Response(
                type: type, connection: slide.connection, visit: slide.visit, action: "advance", offset: offset)
        }
        let first = state.enter(0)
        XCTAssertFalse(state.accept(message(first), samples: 0))
        XCTAssertFalse(state.accept(message(first, "ready"), samples: 0))
        XCTAssertFalse(state.accept(message(first, offset: 100), samples: 0))
        XCTAssertFalse(state.accept(message(first), samples: 80000))
        XCTAssertTrue(state.accept(message(first, offset: 76000), samples: 80000))
        XCTAssertFalse(state.accept(message(first, offset: 76000), samples: 80000))
        let final = state.enter(2)
        _ = state.accept(message(final, "ready"), samples: 0)
        XCTAssertFalse(state.accept(message(final), samples: 0))
        let revisit = state.enter(0)
        _ = state.accept(message(first, "ready"), samples: 0)
        XCTAssertFalse(state.ready)
        _ = state.accept(message(revisit, "ready"), samples: 0)
        XCTAssertFalse(state.accept(message(first), samples: 0))
        XCTAssertTrue(state.accept(message(revisit), samples: 0))
    }
}
