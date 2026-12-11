import CryptoKit
import Foundation

extension Transport {
    static func signed(_ arn: String, credentials: Credentials, date: Date, session: String) throws -> URLRequest {
        let region = try region(arn)
        let service = "bedrock-agentcore"
        let host = "\(service).\(region).amazonaws.com"
        let path =
            "/runtimes/"
            + arn.replacingOccurrences(of: ":", with: "%3A")
            .replacingOccurrences(of: "/", with: "%2F") + "/ws"
        let timestamp = signingTimestamp(date)
        let day = String(timestamp.prefix(8))
        let scope = "\(day)/\(region)/\(service)/aws4_request"
        var headers = [
            "host": host, "x-amz-date": timestamp, "x-amzn-bedrock-agentcore-runtime-session-id": session,
        ]
        headers["x-amz-security-token"] = credentials.sessionToken
        let sorted = headers.sorted { $0.key < $1.key }
        let signedHeaders = sorted.map(\.key).joined(separator: ";")
        let canonicalHeaders = sorted.map { "\($0.key):\($0.value)\n" }.joined()
        let canonical = [
            "GET", path.replacingOccurrences(of: "%", with: "%25"), "", canonicalHeaders,
            signedHeaders, hash(""),
        ].joined(separator: "\n")
        let signingKey = [day, region, service, "aws4_request"].reduce(
            Data(("AWS4" + credentials.secretAccessKey).utf8), mac)
        let signature = hex(mac(signingKey, "AWS4-HMAC-SHA256\n\(timestamp)\n\(scope)\n\(hash(canonical))"))
        guard let url = URL(string: "wss://\(host)\(path)") else {
            throw Failure("Invalid AgentCore runtime ARN.")
        }
        var request = URLRequest(url: url)
        for (name, value) in headers where name != "host" { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue(
            "AWS4-HMAC-SHA256 Credential=\(credentials.accessKeyID)/\(scope), SignedHeaders=\(signedHeaders), Signature=\(signature)",
            forHTTPHeaderField: "Authorization")
        return request
    }

    private static func signingTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }

    private static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
    private static func hash(_ text: String) -> String { hex(SHA256.hash(data: Data(text.utf8))) }
    private static func mac(_ key: Data, _ text: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: key)))
    }
}
