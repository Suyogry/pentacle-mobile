import XCTest
@testable import LiveVoicePolicy

final class LiveVoicePolicyTests: XCTestCase {
  func testRefusesUnsafeSetupOrigins() {
    for value in ["http://server.test", "https://user:password@server.test", "https://server.test/path", "https://server.test?token=x", "https://server.test/#fragment", "https://server.test\\@evil.test", " https://server.test", "https://server.test:0"] {
      XCTAssertNil(LiveVoiceValidation.origin(value), value)
    }
    XCTAssertEqual(LiveVoiceValidation.origin("https://Home.Example.test/")?.absoluteString, "https://home.example.test")
    XCTAssertNotNil(LiveVoiceValidation.origin("https://home.example.test:8443"))
  }
  func testEndAndInterruptionInvalidateEveryPendingCallback() {
    var policy = LiveVoicePolicy(); let first = policy.begin()!
    XCTAssertNil(policy.begin())
    policy.end(.interrupted)
    XCTAssertFalse(policy.transition(.listening, epoch: first))
    let second = policy.begin()!
    XCTAssertFalse(policy.current(first))
    XCTAssertTrue(policy.transition(.connecting, epoch: second))
    policy.end(); XCTAssertFalse(policy.transition(.speaking, epoch: second))
  }
  func testPairingRetiresPersistedContinuationButAudioEndKeepsIt() {
    let suite = "pentacle.live-voice-test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = LiveVoiceContinuationStore(defaults: defaults)
    let origin = URL(string: "https://home.example.test")!
    let conversation = UUID().uuidString
    XCTAssertTrue(store.remember(conversation, origin: origin))
    var audio = LiveVoicePolicy(); _ = audio.begin(); audio.end()
    XCTAssertEqual(store.load(origin: origin), conversation)
    store.resetPairing()
    XCTAssertNil(LiveVoiceContinuationStore(defaults: UserDefaults(suiteName: suite)!).load(origin: origin))
  }
  func testOldResponsesAndAcknowledgementsCannotUndoStopSpeaking() {
    var fence = LiveVoicePlaybackFence()
    let control = fence.stop(); fence.observeResponse(epoch: "0")
    XCTAssertTrue(fence.suppressed)
    XCTAssertTrue(fence.acknowledge(generation: control, epoch: 1))
    XCTAssertTrue(fence.suppressed)
    fence.observeResponse(epoch: "1"); XCTAssertFalse(fence.suppressed)
    let old = fence.stop(); let current = fence.stop(); fence.observeResponse(epoch: "3")
    XCTAssertFalse(fence.acknowledge(generation: old, epoch: 2)); XCTAssertTrue(fence.suppressed)
    XCTAssertTrue(fence.acknowledge(generation: current, epoch: 3)); XCTAssertFalse(fence.suppressed)
    XCTAssertEqual(LiveVoicePolicy.terminalServerState("interrupted"), .interrupted)
    XCTAssertNil(LiveVoicePolicy.terminalServerState("listening"))
  }
  func testExpiredMalformedOrCrossProtocolAnswersNeverOpenAudio() {
    let now = Date(timeIntervalSince1970: 1000)
    var answer: [String: Any] = ["protocol": 1, "session_id": UUID().uuidString, "conversation_id": UUID().uuidString,
      "sdp": "v=0\r\n", "expires_at": "1970-01-01T00:20:00Z"]
    XCTAssertTrue(LiveVoiceValidation.sessionAnswer(answer, now: now))
    answer["expires_at"] = "1970-01-01T00:00:01Z"
    XCTAssertFalse(LiveVoiceValidation.sessionAnswer(answer, now: now))
    answer["expires_at"] = "1970-01-01T00:20:00Z"; answer["session_id"] = "../../another"
    XCTAssertFalse(LiveVoiceValidation.sessionAnswer(answer, now: now))
    answer["session_id"] = UUID().uuidString; answer["protocol"] = 2
    XCTAssertFalse(LiveVoiceValidation.sessionAnswer(answer, now: now))
    answer["protocol"] = 1; answer["sdp"] = "v=0" + String(repeating: "x", count: 65536)
    XCTAssertFalse(LiveVoiceValidation.sessionAnswer(answer, now: now))
  }
}
