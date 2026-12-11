import Foundation

// Only one blocking stdin reader exists, including across WebSocket reconnects.
final class Console: @unchecked Sendable {
    private let lock = NSLock()
    private var sink: ((String) -> Void)?
    private var started = false
    private var done = false

    func attach(_ sink: @escaping (String) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        self.sink = sink
        if done {
            sink("/quit")
            return
        }
        guard !started else { return }
        started = true
        DispatchQueue.global().async {
            while let line = readLine(), line != "/quit" {
                self.lock.withLock { self.sink?(line) }
            }
            self.lock.withLock {
                self.done = true
                self.sink?("/quit")
            }
        }
    }

    func detach() { lock.withLock { sink = nil } }
}
