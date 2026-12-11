import CryptoKit
import Foundation

struct Credentials: Decodable {
    let AccessKeyId: String
    let SecretAccessKey: String
    let SessionToken: String?

    static func profile() throws -> Credentials {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-f", "-c", "aws configure export-credentials --format process"]
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Failure("AWS profile unavailable. Refresh your AWS login.")
        }
        return try JSONDecoder().decode(Self.self, from: data)
    }
}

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

    static func signed(_ arn: String, credentials: Credentials, date: Date, session: String) throws -> URLRequest {
        let region = try region(arn)
        let service = "bedrock-agentcore"
        let host = "\(service).\(region).amazonaws.com"
        let path =
            "/runtimes/"
            + arn.replacingOccurrences(of: ":", with: "%3A")
            .replacingOccurrences(of: "/", with: "%2F") + "/ws"
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let timestamp = formatter.string(from: date)
        let day = String(timestamp.prefix(8))
        let scope = "\(day)/\(region)/\(service)/aws4_request"
        var headers = [
            "host": host, "x-amz-date": timestamp, "x-amzn-bedrock-agentcore-runtime-session-id": session,
        ]
        headers["x-amz-security-token"] = credentials.SessionToken
        let names = headers.keys.sorted()
        let signedHeaders = names.joined(separator: ";")
        let canonicalHeaders = names.map { "\($0):\(headers[$0]!)\n" }.joined()
        func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
        func hash(_ text: String) -> String { hex(SHA256.hash(data: Data(text.utf8))) }
        func mac(_ key: Data, _ text: String) -> Data {
            Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: key)))
        }
        let canonical = [
            "GET", path.replacingOccurrences(of: "%", with: "%25"), "", canonicalHeaders,
            signedHeaders, hash(""),
        ].joined(separator: "\n")
        let signingKey = [day, region, service, "aws4_request"].reduce(
            Data(("AWS4" + credentials.SecretAccessKey).utf8), mac)
        let signature = hex(mac(signingKey, "AWS4-HMAC-SHA256\n\(timestamp)\n\(scope)\n\(hash(canonical))"))
        var request = URLRequest(url: URL(string: "wss://\(host)\(path)")!)
        for (name, value) in headers where name != "host" { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue(
            "AWS4-HMAC-SHA256 Credential=\(credentials.AccessKeyId)/\(scope), SignedHeaders=\(signedHeaders), Signature=\(signature)",
            forHTTPHeaderField: "Authorization")
        return request
    }

    static func request(remote: Bool) throws -> URLRequest {
        let env = ProcessInfo.processInfo.environment
        if remote {
            guard let arn = env["SLIDEPILOT_RUNTIME_ARN"] else {
                throw Failure("Set SLIDEPILOT_RUNTIME_ARN first.")
            }
            _ = try region(arn)
            return try signed(arn, credentials: .profile(), date: Date(), session: UUID().uuidString)
        }
        guard let port = UInt16(env["PORT"] ?? "8080"), port != 0,
            let url = URL(string: "ws://127.0.0.1:\(port)/ws")
        else { throw Failure("Invalid PORT.") }
        return URLRequest(url: url)
    }
}
