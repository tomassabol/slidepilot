import Foundation

struct Pause: Encodable {
    let type = "pause"
    let connection: String
    let visit: Int
}

struct Transcript: Encodable {
    let type = "text"
    let connection: String
    let visit: Int
    let text: String
}

struct Visit: Encodable {
    let type = "slide"
    let version = 1
    let mode: String
    let connection: String
    let visit: Int
    let current: Context
    let next: Context?
    let metrics: Bool
    let transcript: Bool
}

struct CueEvidence: Decodable {
    let reason: String
    let matches: Int?
    let total: Int?
    let ending: String?
    let coverage: Double?
    let terms: [String]?
}

struct Response: Decodable {
    let type: String
    let connection: String
    let visit: Int
    let action: String?
    let offset: Int?
    var text: String? = nil
    var evidence: CueEvidence? = nil
    var unavailable: Bool? = nil
    var approved: Bool? = nil
    var latencyMs: Int? = nil
    var inputTokens: Int? = nil
    var outputTokens: Int? = nil
}
