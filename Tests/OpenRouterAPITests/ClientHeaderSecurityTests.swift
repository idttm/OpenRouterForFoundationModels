import Foundation
import Testing

@testable import OpenRouterAPI

@Suite struct ClientHeaderSecurityTests {
  @Test func extraHeadersCannotOverrideAuthorization() async throws {
    final class CaptureTransport: HTTPTransport, @unchecked Sendable {
      var last: URLRequest?
      func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        last = request
        let body = Data(#"{"data":[]}"#.utf8)
        let resp = HTTPURLResponse(
          url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil
        )!
        return (body, resp)
      }
      func bytes(for request: URLRequest) async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse) {
        last = request
        let resp = HTTPURLResponse(
          url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil
        )!
        return (AsyncThrowingStream { $0.finish() }, resp)
      }
    }

    let transport = CaptureTransport()
    let client = OpenRouterClient(
      configuration: .init(auth: .apiKey("real-secret-key"), baseURL: URL(string: "https://openrouter.ai/api/v1")!),
      transport: transport
    )
    _ = try await client.listModels(headers: [
      "Authorization": "Bearer stolen",
      "X-App-Token": "app",
      "Host": "evil.example",
    ])

    let auth = transport.last?.value(forHTTPHeaderField: "Authorization")
    #expect(auth == "Bearer real-secret-key")
    #expect(transport.last?.value(forHTTPHeaderField: "X-App-Token") == "app")
    // Host should not be attacker-controlled via extras (URL host is openrouter)
    #expect(transport.last?.url?.host == "openrouter.ai")
  }
}
