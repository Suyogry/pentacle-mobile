// Standalone Foundation URLSession transport fixture. Invoked by the portable
// runner; it does not exercise network TLS, iOS Keychain or microphone hardware.
import Foundation

final class VoiceFixtureProtocol: URLProtocol {
  static let lock = NSLock()
  static var requests = [URLRequest]()
  static var code = 200
  static var body = "{\"protocol\":1,\"ready\":true}"
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    Self.lock.lock(); Self.requests.append(request); let code = Self.code; let body = Self.body; Self.lock.unlock()
    let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil,
      headerFields: ["Content-Type": "application/json"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(body.utf8))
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
      VoiceFixtureProtocol.lock.lock()
      let beforeUnavailable = VoiceFixtureProtocol.requests.count
      VoiceFixtureProtocol.code = 404; VoiceFixtureProtocol.body = "{\"error\":\"voice_conversation_unavailable\"}"
      VoiceFixtureProtocol.lock.unlock()
      do { _ = try await client.request("/api/voice/v1/sessions", method: "POST", body: ["request_id": UUID().uuidString], credential: credential); fatalError("old owner conversation accepted") }
      catch { require(error as? LiveVoiceFailure == .conversation_unavailable, "owner-bound 404 classified for explicit recovery") }
      VoiceFixtureProtocol.lock.lock(); let afterUnavailable = VoiceFixtureProtocol.requests.count; VoiceFixtureProtocol.lock.unlock()
      require(afterUnavailable == beforeUnavailable + 1, "no automatic provider retry after unavailable conversation")
      VoiceFixtureProtocol.lock.lock(); VoiceFixtureProtocol.body = "{\"error\":\"voice_route_not_found\"}"; VoiceFixtureProtocol.lock.unlock()
      do { _ = try await client.request("/api/voice/v1/status", credential: credential); fatalError("missing route accepted") }
      catch { require(error as? LiveVoiceFailure == .server_unavailable, "other 404 does not reset conversation") }
      VoiceFixtureProtocol.lock.lock(); VoiceFixtureProtocol.code = 200; VoiceFixtureProtocol.body = "{\"protocol\":1,\"ready\":true}"; VoiceFixtureProtocol.lock.unlock()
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

func exerciseVoiceContinuationOwnership() {
  let suite = "pentacle.live-voice-fixture." + UUID().uuidString
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let store = LiveVoiceContinuationStore(defaults: defaults)
  let home = URL(string: "https://home.example.test")!
  let other = URL(string: "https://other.example.test")!
  let conversation = UUID().uuidString
  // Reproduce the old persisted origin-only entry, then perform the production
  // explicit-pairing reset used by Configure/Forget before changing credentials.
  defaults.set(conversation, forKey: "pentacle.voice.conversation." + home.absoluteString)
  defaults.set("keep", forKey: "unrelated-preference")
  require(store.load(origin: home) == conversation, "legacy continuation readable before pairing")
  store.resetPairing()
  require(store.load(origin: home) == nil, "same-host token rotation retires legacy owner")
  let cold = LiveVoiceContinuationStore(defaults: UserDefaults(suiteName: suite)!)
  require(cold.load(origin: home) == nil, "cold reload cannot recover old owner continuation")
  require(defaults.string(forKey: "unrelated-preference") == "keep", "pairing touches only owned keys")
  require(store.remember(conversation, origin: home), "current grant can remember continuation")
  var audio = LiveVoicePolicy(); _ = audio.begin(); audio.end(); _ = audio.begin()
  require(store.load(origin: home) == conversation, "ordinary End/Start preserves same-grant continuation")
  require(cold.load(origin: home) == conversation, "same-grant cold reload preserves continuation")
  store.resetPairing()
  require(store.load(origin: home) == nil, "token to tailnet pairing retires continuation")
  require(store.remember(conversation, origin: home), "new owner conversation can be saved")
  require(store.remember(UUID().uuidString, origin: other), "other origin fixture saved")
  store.clear(origin: home)
  require(store.load(origin: home) == nil && store.load(origin: other) != nil, "unavailable current conversation clears only its origin")
  store.resetPairing()
  require(store.load(origin: other) == nil, "Forget removes all prior pairing continuations")
  require(!store.remember("not-a-conversation", origin: home), "malformed continuation rejected")
  print("LIVE_VOICE_CONTINUATION_OWNERSHIP_PASS")
}

func exerciseVoicePlaybackAndTermination() {
  var fence = LiveVoicePlaybackFence()
  let first = fence.stop()
  fence.observeResponse(epoch: "0")
  require(fence.suppressed, "old response cannot unmute before control ack")
  require(fence.acknowledge(generation: first, epoch: 1), "current stop ack accepted")
  require(fence.suppressed, "old response cannot unmute after control ack")
  fence.observeResponse(epoch: nil); fence.observeResponse(epoch: "bad"); fence.observeResponse(epoch: "-1")
  require(fence.suppressed, "missing or malformed metadata never unmutes")
  fence.observeResponse(epoch: "1")
  require(!fence.suppressed, "new server epoch after ack can resume")
  let second = fence.stop(); let third = fence.stop()
  fence.observeResponse(epoch: "3")
  require(fence.suppressed, "future response still waits for control ack")
  require(!fence.acknowledge(generation: second, epoch: 2), "stale overlapping ack refused")
  require(fence.suppressed, "stale ack keeps playback off")
  require(fence.acknowledge(generation: third, epoch: 3), "latest ack accepted")
  require(!fence.suppressed, "ack joins already observed fresh response")
  for state in ["closed", "error", "interrupted"] {
    require(LiveVoicePolicy.terminalServerState(state) != nil, "terminal server state ends audio")
  }
  for state in ["connecting", "listening", "speaking", "unknown"] {
    require(LiveVoicePolicy.terminalServerState(state) == nil, "active state never causes terminal cleanup")
  }
  print("LIVE_VOICE_PLAYBACK_TERMINATION_PASS")
}

func exerciseInterruptedCaptureLease() {
  let lease = VoiceAudioLease(); let owner = "retained:reset-fixture"
  require(lease.acquire(owner), "retained capture admitted")
  var capture = VoiceCapturePolicy()
  _ = capture.handle(.init("start", recordingId: "take", admission: 0))
  var ready = VoiceCapturePolicy.Event("startReady"); ready.sessionActive = true
  _ = capture.handle(ready)
  _ = capture.handle(.init("pause", recordingId: "take"))
  require(capture.state == .paused && capture.retainsAudioLease, "paused recording retains lease")
  require(!lease.acquire("live:next"), "live capture cannot steal resumable note")
  let reset = capture.handle(.init("mediaReset"))
  require(capture.state == .interrupted && reset.actions.contains(.stop), "media reset terminates native recording")
  _ = capture.handle(.init("stop", recordingId: "take"))
  require(capture.state == .interrupted, "stop preserves reset diagnostic")
  if !capture.retainsAudioLease { lease.release(owner) }
  require(lease.acquire("live:next"), "finalized interrupted capture releases audio ownership")
  require(!lease.release(owner) && lease.owns("live:next"), "old capture cleanup cannot release new owner")
  print("LIVE_VOICE_INTERRUPTED_CAPTURE_LEASE_PASS")
}
