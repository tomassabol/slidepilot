import Foundation

enum Transport {
    // Restrict signed requests to the AWS endpoint derived from a validated runtime ARN.
    static func region(_ arn: String) throws -> String {
        guard
            arn.range(
                of: #"^arn:aws:bedrock-agentcore:[a-z]{2}-[a-z]+-[0-9]:[0-9]{12}:runtime/[A-Za-z0-9_-]+$"#,
                options: .regularExpression) != nil
        else { throw Failure("Invalid AgentCore runtime ARN.") }
        return String(arn.split(separator: ":")[3])
    }

    static func request(arn: String?) throws -> URLRequest {
        if let arn {
            _ = try region(arn)
            return try signed(arn, credentials: .profile(), date: Date(), session: UUID().uuidString)
        }
        guard let port = UInt16(ProcessInfo.processInfo.environment["PORT"] ?? "8080"), port != 0,
            let url = URL(string: "ws://127.0.0.1:\(port)/ws")
        else { throw Failure("Invalid PORT.") }
        return URLRequest(url: url)
    }
}
