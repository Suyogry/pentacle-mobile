# Optional voice companion and CarPlay

This source adds a native live voice surface for an existing Pentacle home
server. The voice model handles conversation; the home server's persistent
assistant retains commands, task ownership, permissions and agent coordination.
Ordinary voice notes, their explicit Send workflow, and biometric lifecycle
consent retain their existing behavior. Public builds leave live voice off.

## What is implemented and what remains unverified

The source includes native audio-only WebRTC, a native app-owned session manager,
an authenticated HTTPS client, separate Keychain setup, phone controls and a
CarPlay scene. The phone's audio goes to the home server's voice media worker,
not to a provider. The server chooses where speech is recognized and
synthesized (a local speech service, such as one on a Mac, or a cloud provider),
runs the conversation model (OpenAI, or the Claude or Codex CLI), and owns
response creation and tool dispatch. The phone does not run tools or interpret
speech as shell commands.

How the companion converses is decided on the server: answering from memory,
reading back every action before it is sent, letting short acknowledgements
such as "mhm" pass while it speaks, and repair. A server upgrade changes this
behavior without a phone update. See the home server's voice companion guide.

Portable checks exercise the actual Swift origin/session/epoch/audio-lease
policies and Foundation HTTP boundary, TS controller and settings component,
scene configuration, existing capture and consent regressions. Type checking and
an Expo iOS JavaScript export are source/bundle checks.

**No native iOS, WebRTC or CarPlay build or physical audio result has been
established by those checks.** Full Xcode with the applicable iOS SDK, native
dependency resolution, Apple entitlement/signing, configured Release qualification,
and an actual locked phone/car are required before claiming device readiness.
The CarPlay start-list and voice-template transition also need review against
the granted category and actual platform behavior. Live API recognition,
interruptibility, latency and cost require provider access and listening tests.

## Build and pair

1. Prepare the home web host's optional voice companion using its documentation.
   It must have an authenticated daemon connection, a configured persistent
   assistant, ready speech and reasoning routes (provider credentials only when
   a route uses a cloud provider) and a private canonical HTTPS origin.
   Keep access private, for example through Tailscale Serve. Do not expose the
   room microphone server to the phone.
2. In gitignored `pentacle.config.local.ts`, add
   `features: { voiceCompanion: true }`, retaining any existing assistant feature
   settings. This enables phone setup only; it starts no recording or paid call.
3. For CarPlay, additionally set `features.carPlayVoice: true` **only after
   obtaining Apple's `com.apple.developer.carplay-voice-based-conversation`
   entitlement**. The category requires iOS 26.4 or later. The native code uses
   iOS 27 navigation controls only behind availability checks. Do not assume an
   entitlement can be enabled by changing a plist alone.
4. Follow [native builds](PENTACLE_MOBILE_BUILD.md). Prebuild regenerates the iOS
   project; the scene/config plugins and local Expo modules own these changes.
   The native voice pod pins the community distribution `WebRTC-lib` 158.0.0.
   A changed native dependency requires the documented full qualification.
5. Unlock the phone, open Settings → Voice companion, and enter the HTTPS origin
   of the web host, with no path/query/credentials. For token-auth hosts, enter **its web login token**
   in the secure field. Do not enter the daemon token or provider API key.
   The native client supports the server's explicit authenticated native voice
   access. For hosts using Tailscale identity authentication, explicitly select
   Use Tailscale identity; the native client sends no bearer token and the trusted
   Serve proxy supplies identity. It does not implement a browser login or set
   Tailscale identity headers itself.
6. Save setup, then explicitly select Start conversation. Grant microphone access
   on the unlocked phone. Pairing and permission setup must finish before driving.

Audio goes to the home server, which may pass it to a cloud provider and incur
API charges, depending on its speech and reasoning routes. Provider and daemon
credentials stay on the home server. The voice web token is
stored separately on this phone with `AfterFirstUnlockThisDeviceOnly`; setup does
not weaken the existing Face ID consent key or expose a token getter to JS.
Saving clears the token input. Forget setup removes the native credential;
signing out of Pentacle or changing its enrolled identity/endpoint also ends and
forgets this separately paired surface. Refreshing the same identity does not.

## Conversation controls and recovery

Start is always explicit. Connecting a car or restoring a scene alone does not
start the microphone or a paid call. CarPlay initially offers Talk to Pentacle;
selecting it opens the voice-control template. Query answers are spoken, not
displayed on the car screen. On iOS 27, the template also offers Mute and End.
Earlier supported systems use the server's spoken conversation controls.

**In a car without the CarPlay entitlement**, start the conversation on the
phone before driving and lock it. The live audio session allows Bluetooth
hands-free, so a car connected over Bluetooth or CarPlay carries the microphone
and the speech; there is no car-screen control. Connecting the car during a
conversation keeps it going; losing the current audio device ends it, as below.

Mute disables the phone's outgoing microphone track. Stop speaking suppresses
playback and asks the server to cancel/clear only the spoken response. End closes
WebRTC and the provider session; it does not cancel work already accepted by the
assistant. Task cancellation is a separate spoken request with a server receipt.
Playback stays suppressed until the current Stop control is acknowledged and a
new server-issued response carries its acknowledged playback epoch. Delayed old
response events and stale acknowledgements cannot undo Stop. The phone sends at
most one Stop request at a time and coalesces any later pending Stop control.

Calls, loss of the current audio device, media reset, failed transport/data-channel loss,
or a CarPlay disconnection end the current audio session. There is no automatic
microphone restart. A transient ICE disconnect gets five seconds to recover the
same connection/audio session; a longer outage ends it. Explicitly start again
when ready. The server conversation
ID is retained, but accepted task messages are never resubmitted by this client.
Explicit Save setup, Forget setup, signout or an enrolled identity/endpoint
change retires stored continuation IDs before changing the pairing. This includes
older origin-only entries, so a different token or Tailscale identity cannot
inherit an earlier owner's conversation. Ordinary End/Start keeps the same
pairing's continuation. If the server reports that the conversation is unavailable,
audio ends and the UI offers Start new conversation. Only that explicit action
creates a fresh conversation; there is no automatic provider retry or command
replay, and previously accepted server tasks keep running.
A server status refresh that fails ends the audio session with an actionable
error. Server idle/absolute limits bound orphaned provider resources if closure
cannot be delivered over the network.
The persisted server state `interrupted` is terminal too, including after a home
server restart; the phone ends its microphone/peer and requires explicit Start.

The native voice manager exclusively leases the process audio session. Finish or
discard an existing retained recording before starting live voice. End live voice
before recording a voice note. A paused note keeps its lease until stop/discard.
Stale cleanup cannot deactivate a newer owner's audio session.
An interrupted voice note retains its diagnostic state after finalization, but
releases audio ownership; a paused, resumable note continues to hold its lease.
The native owner retains its lease while WebRTC asynchronously deactivates.
If shutdown cannot establish quiescence, new audio admissions stay blocked and
the UI reports the problem rather than treating a timeout as permission to steal
the audio session. This SDK handoff still requires configured native proof.

Spoken answers to ordinary pending operator questions are bound and validated by
the server. This client has no general decision/daemon RPC endpoint. Existing
signed lifecycle consent still requires its established biometric ceremony.
When several decisions are pending or wording is uncertain, the server must ask
which action is intended. A connected device establishes a session's identity;
it does not prove who is speaking in the car.

## Native HTTP contract

The client pins an HTTPS **origin**, using platform TLS validation. It does not
accept arbitrary paths, redirects, self-signed-certificate exceptions or
provider URLs. Each request sends `Authorization: Bearer <web-login-token>` and
`X-Pentacle-Client: native` in token mode; explicit Tailscale identity mode omits
the bearer. Neither mode sends browser `Origin` or forged identity headers.
The web host must explicitly authenticate this native path and validate Host;
this marker alone grants no access. Responses and requests are bounded.

| Endpoint beneath `/api/voice/v1` | Request/result |
| --- | --- |
| `GET /status` | Protocol 1, enabled/ready/reason, backend/assistant availability, provider/model |
| `POST /sessions` | Stable UUID request ID, SDP, optional prior conversation UUID → session UUID, conversation UUID, SDP answer and ISO expiry |
| `GET /sessions/:id` | Session/conversation identity, state, backend readiness, bounded updates, pending decision and expiry |
| `POST /sessions/:id/stop-speaking` | UUID request ID → numeric `playback_epoch`; spoken-response control only |
| `POST /sessions/:id/close` | UUID request ID; end audio only |

The `oai-events` data channel is observation-only. The home server's sideband owns
final-ASR/audio-item correlation, response creation, dispatch and permission
decisions. Neither UI nor provider fields can choose arbitrary daemon verbs.
Server-created response metadata carries `voice_playback_epoch` as a decimal
string; the native playback fence joins that metadata with the acknowledged Stop
epoch. A server without this acknowledgement field cannot resume playback after
Stop and needs updating.

## Checks

```sh
node scripts/test-live-voice-policy.cjs
npx jest --runInBand --runTestsByPath tests/liveVoice.test.ts tests/liveVoiceSettings.test.tsx tests/sceneLifecycle.test.ts tests/voiceRecordingEngine.test.ts tests/privilegedConsent.test.tsx
npm run test:unit
npm run typecheck
npm run validate
```

With XCTest available, also run `swift test --package-path
modules/pentacle-voice-capture` and `swift test --package-path
modules/pentacle-live-voice`. The portable runner uses the actual Foundation Swift
sources and a fixture URLSession transport; it does not replace native tests.
The runner also checks the native status, session-answer, session-read,
Stop acknowledgement and data-channel event validation against
`modules/pentacle-live-voice/tests/server_contract.json`. That file is a synthetic
capture of the home server's native routes, with identifiers and expiry
replaced. Refresh it from a new capture when the server's voice contract
changes. Set `PENTACLE_VOICE_SESSION_FIXTURE` to another synthetic session-answer
JSON file to check that file as well.
Follow the native release matrix for a configured Release artifact, then test
locked-phone start, interruptions, routes, incoming calls/navigation, denied mic,
cellular transitions, reconnect without duplicate work, and wired/wireless CarPlay.
Do not report an Expo JS export as a native app build.
