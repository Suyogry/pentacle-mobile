'use strict';
// Execute the production Foundation-only Swift policies with CommandLineTools.
// This is not an iOS, CarPlay, WebRTC or acoustic qualification gate.
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const root = path.resolve(__dirname, '..');
const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'pentacle-live-policy-'));
const main = `import Foundation
func require(_ value: @autoclosure () -> Bool, _ label: String) {
  if !value() { fatalError(label) }
}
let lease = VoiceAudioLease()
require(lease.acquire("retained:a"), "retained admitted")
require(!lease.acquire("live:b"), "second owner blocked")
require(!lease.release("live:b"), "wrong cleanup blocked")
require(lease.owns("retained:a"), "retained preserved")
require(lease.release("retained:a"), "retained released")
require(lease.acquire("live:b"), "live admitted")
require(!lease.release("retained:a"), "stale cleanup blocked")
require(lease.owns("live:b"), "live preserved")
let concurrent = VoiceAudioLease()
let lock = NSLock(); var winners = 0
DispatchQueue.concurrentPerform(iterations: 64) { id in
  if concurrent.acquire("owner-\\(id)") { lock.lock(); winners += 1; lock.unlock() }
}
require(winners == 1, "exactly one concurrent winner")
require(!concurrent.acquire(""), "empty owner refused")
for value in ["http://home.test", "https://user:secret@home.test", "https://home.test/path", "https://home.test?token=x", "https://home.test#x", "https://home.test\\\\@evil.test", " https://home.test", "https://home.test:0"] {
  require(LiveVoiceValidation.origin(value) == nil, "unsafe origin refused")
}
require(LiveVoiceValidation.origin("https://Home.Test/")?.absoluteString == "https://home.test", "origin normalized")
var policy = LiveVoicePolicy(); let epoch = policy.begin()!
require(policy.begin() == nil, "double start refused")
policy.end(.interrupted)
require(!policy.transition(.listening, epoch: epoch), "late callback refused")
let next = policy.begin()!
require(!policy.current(epoch), "old epoch refused")
require(policy.transition(.connecting, epoch: next), "new epoch admitted")
policy.end(); require(!policy.current(next), "end invalidates callback")
let now = Date(timeIntervalSince1970: 1000)
var answer: [String: Any] = ["protocol": 1, "session_id": UUID().uuidString, "conversation_id": UUID().uuidString,
  "sdp": "v=0\\r\\n", "expires_at": "1970-01-01T00:20:00Z"]
require(LiveVoiceValidation.sessionAnswer(answer, now: now), "valid answer admitted")
answer["expires_at"] = "1970-01-01T00:00:01Z"
require(!LiveVoiceValidation.sessionAnswer(answer, now: now), "expired answer refused")
answer["expires_at"] = "1970-01-01T00:20:00Z"; answer["session_id"] = "../../other"
require(!LiveVoiceValidation.sessionAnswer(answer, now: now), "malformed id refused")
answer["session_id"] = UUID().uuidString; answer["protocol"] = 2
require(!LiveVoiceValidation.sessionAnswer(answer, now: now), "unknown protocol refused")
answer["protocol"] = 1; answer["sdp"] = "v=0" + String(repeating: "x", count: 65536)
require(!LiveVoiceValidation.sessionAnswer(answer, now: now), "oversized SDP refused")
print("LIVE_VOICE_POLICY_PASS")
try exerciseVoiceHTTPBoundary()
exerciseVoiceContinuationOwnership()
exerciseVoicePlaybackAndTermination()
exerciseInterruptedCaptureLease()
if CommandLine.arguments.count > 1 {
  let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
  let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
  require(LiveVoiceValidation.sessionAnswer(value), "server session fixture compatible")
  print("LIVE_VOICE_SERVER_FIXTURE_PASS")
}
`;
try {
  fs.writeFileSync(path.join(temp, 'main.swift'), main);
  const sources = [
    path.join(root, 'modules/pentacle-voice-capture/ios/VoiceAudioLease.swift'),
    path.join(root, 'modules/pentacle-voice-capture/ios/VoiceCapturePolicy.swift'),
    path.join(root, 'modules/pentacle-live-voice/ios/LiveVoicePolicy.swift'),
    path.join(root, 'modules/pentacle-live-voice/ios/LiveVoiceCredentials.swift'),
    path.join(root, 'modules/pentacle-live-voice/tests/HTTPBoundaryHarness.swift'),
    path.join(temp, 'main.swift'),
  ];
  const binary = path.join(temp, 'policy');
  const build = spawnSync('swiftc', [...sources, '-o', binary], { encoding: 'utf8', timeout: 90000 });
  if (build.status !== 0) throw new Error(`Swift policy compilation failed: ${build.stderr || build.error}`);
  const fixture = process.env.PENTACLE_VOICE_SESSION_FIXTURE;
  const run = spawnSync(binary, fixture ? [path.resolve(fixture)] : [], { encoding: 'utf8', timeout: 10000 });
  if (run.status !== 0) throw new Error(`Swift policy execution failed: ${run.stderr || run.error}`);
  process.stdout.write(run.stdout);
} finally { fs.rmSync(temp, { recursive: true, force: true }); }
