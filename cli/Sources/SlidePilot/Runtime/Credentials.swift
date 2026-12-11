import Foundation

struct Credentials: Decodable {
    let accessKeyID: String
    let secretAccessKey: String
    let sessionToken: String?

    private enum CodingKeys: String, CodingKey {
        case accessKeyID = "AccessKeyId"
        case secretAccessKey = "SecretAccessKey"
        case sessionToken = "SessionToken"
    }

    static func profile() throws -> Credentials {
        let data = try runProcess(
            "/bin/zsh", arguments: ["-f", "-c", "aws configure export-credentials --format process"],
            failure: "AWS profile unavailable. Refresh your AWS login.")
        return try JSONDecoder().decode(Self.self, from: data)
    }
}
