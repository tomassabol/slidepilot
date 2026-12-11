import Foundation

final class Inputs {
    let queue = EventQueue()
    private var tasks: [Task<Void, Never>] = []
    private let console: Console
    private(set) var hotkey: PauseKey?

    init(console: Console) {
        self.console = console
    }

    func start(socket: RuntimeSocket, options: Options) async throws {
        if options.auto {
            hotkey = try await MainActor.run { [queue] in
                try PauseKey { queue.yield(.line("/pause")) }
            }
        }
        listen { [queue] in
            while !Task.isCancelled {
                let response = try await socket.receive()
                queue.yield(.message(response))
            }
        }
        if options.keynote {
            listen { [queue] in
                while !Task.isCancelled {
                    let position = try Keynote.readPosition()
                    queue.yield(.position(position, ProcessInfo.processInfo.systemUptime))
                    try await Task.sleep(for: .milliseconds(350))
                }
            }
        }
    }

    func listenForCommands(options: Options) {
        if options.pcm == nil {
            console.attach { [queue] line in queue.yield(line == "/quit" ? .stop : .line(line)) }
        }
        if options.canReconnect {
            listen {
                try await Task.sleep(for: .seconds(55 * 60))
                print("AgentCore session nearing expiry · reconnecting in two minutes")
                try await Task.sleep(for: .seconds(120))
                throw URLError(.networkConnectionLost)
            }
        }
    }

    private func listen(_ work: @escaping @Sendable () async throws -> Void) {
        tasks.append(
            Task.detached { [queue] in
                do { try await work() } catch { queue.finish(throwing: error) }
            })
    }

    func stop() {
        queue.finish()
        console.detach()
        for task in tasks { task.cancel() }
        hotkey = nil
    }
}
