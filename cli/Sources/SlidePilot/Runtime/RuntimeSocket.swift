import Foundation

struct RuntimeSocket {
    private let task: URLSessionWebSocketTask

    init(arn: String?) throws {
        let request = try Transport.request(arn: arn)
        task = URLSession.shared.webSocketTask(with: request)
        task.resume()
    }

    func close(reason: String? = nil) {
        task.cancel(with: reason == nil ? .normalClosure : .goingAway, reason: reason.map { Data($0.utf8) })
    }

    func send<T: Encodable>(_ value: T) async throws {
        let data = try JSONEncoder().encode(value)
        guard data.count < 65536 else { throw Failure("Slide context too large for a single frame.") }
        try await task.send(.string(String(decoding: data, as: UTF8.self)))
    }

    func sendAudio(_ data: Data) async throws {
        try await task.send(.data(data))
    }

    func receive() async throws -> Response {
        guard case .string(let json) = try await task.receive() else { throw Failure("Expected a JSON response.") }
        return try JSONDecoder().decode(Response.self, from: Data(json.utf8))
    }

    func failure(_ error: Error, remote: Bool) -> Error {
        if let reason = task.closeReason, !reason.isEmpty {
            return Failure(String(decoding: reason, as: UTF8.self))
        }
        if remote, let status = (task.response as? HTTPURLResponse)?.statusCode, status != 101 {
            return Failure("AgentCore handshake returned HTTP \(status). Check profile, ARN and runtime status.")
        }
        guard let urlError = error as? URLError else { return error }
        if remote { return Failure("AgentCore socket unavailable (\(urlError.errorCode)).") }
        return Failure("Runtime unavailable. Check npm start in runtime/ and PORT.")
    }
}
