import XCTest

@testable import SlidePilot

final class TransportTests: XCTestCase {
    func testRemoteRequestCannotSendCredentialsToCustomHost() throws {
        let profile = #"{"AccessKeyId":"example","SecretAccessKey":"test","SessionToken":"mock"}"#
        let mock = try JSONDecoder().decode(Credentials.self, from: Data(profile.utf8))
        let arn = "arn:aws:bedrock-agentcore:eu-west-1:123456789012:runtime/SlidePilot-test"
        let request = try Transport.signed(arn, credentials: mock, date: Date(), session: UUID().uuidString)
        XCTAssertEqual(request.url?.host, "bedrock-agentcore.eu-west-1.amazonaws.com")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-amz-security-token"), "mock")
        XCTAssertThrowsError(try Transport.region(arn + "?redirect=elsewhere"))
    }
}
