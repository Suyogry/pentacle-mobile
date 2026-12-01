// Standalone Foundation URLSession transport fixture. Invoked by the portable
// runner; it does not exercise network TLS, iOS Keychain or microphone hardware.
import Foundation

final class VoiceFixtureProtocol: URLProtocol {
  static let lock = NSLock()
  static var requests = [URLRequest]()
  static var code = 200
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    Self.lock.lock(); Self.requests.append(request); let code = Self.code; Self.lock.unlock()
    let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil,
      headerFields: ["Content-Type": "application/json"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data("{\"protocol\":1,\"ready\":true}".utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

func exerciseVoiceHTTPBoundary() throws {
  let complete = DispatchSemaphore(value: 0)
  let configuration = URLSessionConfiguration.ephemeral
  configuration.protocolClasses = [VoiceFixtureProtocol.self]
  let client = LiveVoiceHTTP(configuration: configuration)
  let credential = LiveVoiceCredential(origin: URL(string: "https://home.example.test")!, token: "synthetic-private-token")
  Task.detached {
    defer { complete.signal() }
    do {
      let status = try await client.request("/api/voice/v1/status", credential: credential)
      require(status["protocol"] as? Int == 1, "JSON status parsed")
      VoiceFixtureProtocol.lock.lock(); let request = VoiceFixtureProtocol.requests.last!; VoiceFixtureProtocol.lock.unlock()
      require(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-private-token", "voice credential attached")
      require(request.value(forHTTPHeaderField: "X-Pentacle-Client") == "native", "native marker attached")
      require(request.value(forHTTPHeaderField: "Origin") == nil, "native origin absent")
      require(request.url?.absoluteString == "https://home.example.test/api/voice/v1/status", "origin retained")
      do { _ = try await client.request("/api/voice/v1/../cc", credential: credential); fatalError("escaped API accepted") }
      catch { require(error as? LiveVoiceFailure == .invalid_origin, "escaped API refused") }
      VoiceFixtureProtocol.lock.lock(); VoiceFixtureProtocol.code = 401; VoiceFixtureProtocol.lock.unlock()
      do { _ = try await client.request("/api/voice/v1/status", credential: credential); fatalError("unauthorized status accepted") }
      catch { require(error as? LiveVoiceFailure == .unauthorized, "authorization failure classified") }
      VoiceFixtureProtocol.lock.lock(); VoiceFixtureProtocol.code = 200; VoiceFixtureProtocol.lock.unlock()
      _ = try await client.request("/api/voice/v1/status", credential: LiveVoiceCredential(origin: credential.origin, token: ""))
      VoiceFixtureProtocol.lock.lock(); let tailnet = VoiceFixtureProtocol.requests.last!; VoiceFixtureProtocol.lock.unlock()
      require(tailnet.value(forHTTPHeaderField: "Authorization") == nil, "tailnet mode omits bearer")
      require(tailnet.value(forHTTPHeaderField: "Tailscale-User-Login") == nil, "client cannot forge identity")
      let task = URLSession.shared.dataTask(with: URL(string: "https://home.example.test")!)
      let redirect = HTTPURLResponse(url: credential.origin, statusCode: 302, httpVersion: nil, headerFields: nil)!
      client.urlSession(URLSession.shared, task: task, willPerformHTTPRedirection: redirect,
        newRequest: URLRequest(url: URL(string: "https://other.example.test")!)) { redirected in
          require(redirected == nil, "credential redirect refused")
        }
      print("LIVE_VOICE_HTTP_BOUNDARY_PASS")
    } catch { fatalError("Unexpected HTTP boundary failure: \(error)") }
  }
  require(complete.wait(timeout: .now() + 20) == .success, "HTTP fixture bounded")
}
