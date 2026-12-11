import Foundation
import os

enum Event {
    case line(String)
    case message(Response)
    case position(Position, Double)
    case audio(Data, Int)
    case stop
}

typealias EventStream = AsyncThrowingStream<Event, Error>

final class EventQueue: Sendable {
    private let stream: EventStream
    private let continuation: EventStream.Continuation
    private let overflow = OSAllocatedUnfairLock(initialState: false)
    private let backlog = Failure("Event backlog. Restart rehearsal.")

    init() {
        (stream, continuation) = EventStream.makeStream(bufferingPolicy: .bufferingOldest(24))
    }

    var events: AsyncThrowingMapSequence<EventStream, Event> {
        // A dropped pause or slide update invalidates even the events still in the buffer.
        stream.map { event in
            if self.overflow.withLock({ $0 }) { throw self.backlog }
            return event
        }
    }

    func yield(_ event: Event) {
        if case .dropped = continuation.yield(event) {
            overflow.withLock { $0 = true }
            finish(throwing: backlog)
        }
    }

    func finish(throwing error: Error? = nil) {
        continuation.finish(throwing: error)
    }
}
