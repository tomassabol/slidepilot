import Foundation

struct Connection {
    private let arn: String?
    private let canReconnect: Bool

    init(options: Options) throws {
        canReconnect = options.canReconnect
        arn = options.remote ? ProcessInfo.processInfo.environment["SLIDEPILOT_RUNTIME_ARN"] : nil
        if options.remote && arn == nil {
            throw Failure("Use scripts/remote.sh or set SLIDEPILOT_RUNTIME_ARN.")
        }
    }

    func run(_ operation: (RuntimeSocket, Bool) async throws -> Void) async throws {
        var retries = 0
        while true {
            let socket = try RuntimeSocket(arn: arn)
            do {
                try await operation(socket, retries > 0)
                socket.close()
                return
            } catch {
                guard canReconnect, retries < 2, isTransient(error) else {
                    let failure = socket.failure(error, remote: arn != nil)
                    socket.close()
                    throw failure
                }
                socket.close(reason: "Reconnecting")
                retries += 1
                print("Disconnected · manual control · reconnecting without queued audio")
                try await Task.sleep(for: .seconds(retries))
            }
        }
    }

    private func isTransient(_ error: Error) -> Bool {
        guard let error = error as? URLError else { return false }
        return [.networkConnectionLost, .timedOut, .notConnectedToInternet, .cannotConnectToHost]
            .contains(error.code)
    }
}
