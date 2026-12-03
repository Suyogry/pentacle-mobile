import AVFoundation
import Foundation
import UIKit
import WebRTC
import PentacleVoiceCapture

/// App-owned, single live audio session. React screens and the CarPlay scene are
/// observers/controllers; neither owns transport lifetime or interprets tools.
@MainActor final class LiveVoiceSession: NSObject, RTCPeerConnectionDelegate, RTCDataChannelDelegate, RTCAudioSessionDelegate {
  static let shared = LiveVoiceSession()
  static let changed = Notification.Name("PentacleLiveVoiceChanged")
  private var policy = LiveVoicePolicy()
  private let http = LiveVoiceHTTP()
  private let continuations = LiveVoiceContinuationStore()
  private let leaseOwner = "live:" + UUID().uuidString
  private var factory: RTCPeerConnectionFactory?
  private var peer: RTCPeerConnection?
  private var channel: RTCDataChannel?
  private var microphone: RTCAudioTrack?
  private var speakers = [RTCAudioTrack]()
  private var credential: LiveVoiceCredential?
  private var sessionID: String?
  private var conversationID: String?
  private var reason: String?
  private var muted = false
  private var backendConnected = false
  private var updates = [[String: Any]]()
  private var pendingDecision: Any = NSNull()
  private var startTask: Task<Void, Never>?
  private var pollTask: Task<Void, Never>?
  private var deadline: Task<Void, Never>?
  private var connectivityDeadline: Task<Void, Never>?
  private var iceWaiter: CheckedContinuation<String, Error>?
  private var offerWaiter: CheckedContinuation<RTCSessionDescription, Error>?
  private var descriptionWaiter: CheckedContinuation<Void, Error>?
  private var observers = [NSObjectProtocol]()
  private var started = false
  private var audioActive = false
  private var audioConfigured = false
  private var releasingAudio = false
  private var releaseDeadline: Task<Void, Never>?
  private var playback = LiveVoicePlaybackFence()
  private var stopRequestInFlight = false
  private var queuedStopGeneration: Int?

  private override init() {
    super.init()
    RTCAudioSession.sharedInstance().add(self)
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
      guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
        type == AVAudioSession.InterruptionType.began.rawValue else { return }
      Task { @MainActor in self?.end(.interrupted, reason: "interrupted") }
    })
    for name in [AVAudioSession.mediaServicesWereResetNotification, AVAudioSession.mediaServicesWereLostNotification] {
      observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        Task { @MainActor in self?.end(.interrupted, reason: "interrupted") }
      })
    }
    observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
      guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
        raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
      Task { @MainActor in self?.end(.interrupted, reason: "interrupted") }
    })
  }
  var enabled: Bool { Bundle.main.object(forInfoDictionaryKey: "PentacleVoiceCompanionEnabled") as? Bool == true }
  var active: Bool { policy.active }
  func snapshot() -> [String: Any] {
    let saved = try? LiveVoiceCredentials.load()
    return ["protocol": 1, "epoch": policy.epoch, "enabled": enabled, "configured": saved != nil,
      "origin": saved?.origin.absoluteString as Any? ?? NSNull(),
      "auth_mode": saved?.authMode as Any? ?? NSNull(),
      "state": policy.state.rawValue, "muted": muted, "backend_connected": backendConnected,
      "audio_releasing": releasingAudio,
      "reason": reason as Any? ?? NSNull(), "session_id": sessionID as Any? ?? NSNull(),
      "conversation_id": conversationID as Any? ?? NSNull(), "updates": updates,
      "pending_decision": pendingDecision]
  }
  private func publish() { NotificationCenter.default.post(name: Self.changed, object: self) }
  func configure(origin: String, token: String, useTailnetIdentity: Bool = false) throws {
    guard enabled else { throw LiveVoiceFailure.disabled }
    guard UIApplication.shared.applicationState == .active, UIApplication.shared.isProtectedDataAvailable else {
      throw LiveVoiceFailure.foreground_required
    }
    // Validate before replacing a working setup. No session is opened by setup.
    guard LiveVoiceValidation.origin(origin) != nil else { throw LiveVoiceFailure.invalid_origin }
    guard useTailnetIdentity || !token.isEmpty, token.utf8.count <= 4096, token.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else {
      throw LiveVoiceFailure.invalid_token
    }
    end()
    // Explicit pairing retires the previous continuation before replacing the
    // credential; ordinary audio End/Start never performs this reset.
    continuations.resetPairing(); conversationID = nil
    try LiveVoiceCredentials.save(origin: origin, token: token, useTailnetIdentity: useTailnetIdentity)
    reason = nil; publish()
  }
  func forget() throws {
    end(); continuations.resetPairing(); conversationID = nil
    try LiveVoiceCredentials.clear(); publish()
  }
  func start() throws {
    guard enabled else { throw LiveVoiceFailure.disabled }
    guard !releasingAudio else { throw LiveVoiceFailure.audio_busy }
    guard !policy.active else { return }
    let configured = try LiveVoiceCredentials.load()
    guard VoiceAudioLease.shared.acquire(leaseOwner) else { throw LiveVoiceFailure.audio_busy }
    guard let epoch = policy.begin() else { VoiceAudioLease.shared.release(leaseOwner); return }
    credential = configured; reason = nil; muted = false; backendConnected = false
    updates = []; pendingDecision = NSNull(); started = false; playback = LiveVoicePlaybackFence()
    conversationID = continuations.load(origin: configured.origin)
    publish()
    deadline = Task { [weak self] in
      try? await Task.sleep(nanoseconds: 60_000_000_000)
      guard !Task.isCancelled, let self, self.policy.current(epoch), !self.started else { return }
      self.end(.error, reason: "connection_timeout")
    }
    startTask = Task { [weak self] in
      guard let self else { return }
      do {
        let status = try await self.http.request("/api/voice/v1/status", credential: configured)
        try self.check(epoch)
        guard status["protocol"] as? Int == 1 else { throw LiveVoiceFailure.protocol_mismatch }
        guard status["enabled"] as? Bool == true, status["ready"] as? Bool == true else { throw LiveVoiceFailure.server_not_ready }
        let allowed = await self.permission()
        try self.check(epoch)
        guard allowed else { throw LiveVoiceFailure.microphone_denied }
        try self.preparePeer(epoch: epoch)
        let offer = try await self.makeOffer(epoch: epoch)
        try self.check(epoch)
        guard offer.hasPrefix("v=0"), offer.utf8.count <= LiveVoiceValidation.maximumSDPBytes else {
          throw LiveVoiceFailure.protocol_mismatch
        }
        var body: [String: Any] = ["request_id": UUID().uuidString.lowercased(), "sdp": offer]
        if let conversationID = self.conversationID { body["conversation_id"] = conversationID }
        let answer = try await self.http.request("/api/voice/v1/sessions", method: "POST", body: body, credential: configured)
        // Even after cancellation, close a valid returned orphan with the exact
        // original server/credential rather than leaking its paid provider call.
        if let id = answer["session_id"] as? String, LiveVoiceValidation.identifier(id), !self.policy.current(epoch) {
          self.closeRemote(id, credential: configured); return
        }
        try self.check(epoch)
        if let id = answer["session_id"] as? String, LiveVoiceValidation.identifier(id) { self.sessionID = id }
        guard LiveVoiceValidation.sessionAnswer(answer), let id = self.sessionID,
          let sdp = answer["sdp"] as? String, let conversation = answer["conversation_id"] as? String else {
          throw LiveVoiceFailure.protocol_mismatch
        }
        self.conversationID = conversation
        self.continuations.remember(conversation, origin: configured.origin)
        try await self.setDescription(RTCSessionDescription(type: .answer, sdp: sdp), local: false, epoch: epoch)
        try self.check(epoch)
        _ = self.policy.transition(.connecting, epoch: epoch); self.publish()
        self.poll(id: id, epoch: epoch, credential: configured)
      } catch {
        guard self.policy.current(epoch) else { return }
        if error as? LiveVoiceFailure == .conversation_unavailable {
          self.continuations.clear(origin: configured.origin); self.conversationID = nil
          // No provider/session retry here. The user explicitly starts a fresh
          // conversation; accepted server work is neither cancelled nor replayed.
        }
        self.end(.error, reason: (error as? LiveVoiceFailure)?.rawValue ?? "connection_failed")
      }
    }
  }
  private func check(_ epoch: Int) throws {
    guard policy.current(epoch), !Task.isCancelled, VoiceAudioLease.shared.owns(leaseOwner) else { throw LiveVoiceFailure.cancelled }
  }
  private func permission() async -> Bool {
    switch AVAudioSession.sharedInstance().recordPermission {
    case .granted: return true
    case .denied: return false
    default:
      // Permission ceremonies belong on the unlocked phone, never cold CarPlay.
      guard UIApplication.shared.applicationState == .active, UIApplication.shared.isProtectedDataAvailable else { return false }
      return await withCheckedContinuation { continuation in
        AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
      }
    }
  }
  private func preparePeer(epoch: Int) throws {
    try check(epoch)
    if factory == nil { RTCInitializeSSL(); factory = RTCPeerConnectionFactory() }
    let rtcAudio = RTCAudioSession.sharedInstance()
    rtcAudio.useManualAudio = true; rtcAudio.isAudioEnabled = false
    audioConfigured = true // Cleanup also covers partial configuration failure.
    // The SDK reapplies this configuration when its audio unit starts. Setting
    // AVAudioSession only once would be overwritten by its default voiceChat.
    let audioConfiguration = RTCAudioSessionConfiguration.webRTC()
    audioConfiguration.category = AVAudioSession.Category.playAndRecord.rawValue
    audioConfiguration.mode = AVAudioSession.Mode.default.rawValue
    audioConfiguration.categoryOptions = []
    RTCAudioSessionConfiguration.setWebRTC(audioConfiguration)
    rtcAudio.lockForConfiguration(); defer { rtcAudio.unlockForConfiguration() }
    do {
      try rtcAudio.setCategory(AVAudioSession.Category.playAndRecord.rawValue, with: [])
      try rtcAudio.setMode(AVAudioSession.Mode.default.rawValue)
      try rtcAudio.setActive(true); audioActive = true
    } catch { throw LiveVoiceFailure.audio_failed }
    let config = RTCConfiguration(); config.sdpSemantics = .unifiedPlan
    let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
    guard let peer = factory?.peerConnection(with: config, constraints: constraints, delegate: self),
      let source = factory?.audioSource(with: RTCMediaConstraints(mandatoryConstraints: [
        "googEchoCancellation": "true", "googNoiseSuppression": "true", "googAutoGainControl": "true"
      ], optionalConstraints: nil)), let track = factory?.audioTrack(with: source, trackId: "pentacle-microphone") else {
      throw LiveVoiceFailure.connection_failed
    }
    self.peer = peer; microphone = track; track.isEnabled = false
    _ = peer.add(track, streamIds: ["pentacle-voice"])
    let options = RTCDataChannelConfiguration(); options.isOrdered = true
    guard let channel = peer.dataChannel(forLabel: "oai-events", configuration: options) else { throw LiveVoiceFailure.connection_failed }
    self.channel = channel; channel.delegate = self
  }
  private func makeOffer(epoch: Int) async throws -> String {
    guard let peer else { throw LiveVoiceFailure.cancelled }
    let offer: RTCSessionDescription = try await withCheckedThrowingContinuation { continuation in
      self.offerWaiter = continuation
      peer.offer(for: RTCMediaConstraints(mandatoryConstraints: ["OfferToReceiveAudio": "true"], optionalConstraints: nil)) { [weak self] offer, error in
        Task { @MainActor in
          guard let self, peer === self.peer, let waiter = self.offerWaiter else { return }
          self.offerWaiter = nil
          if let offer { waiter.resume(returning: offer) }
          else { waiter.resume(throwing: error ?? LiveVoiceFailure.connection_failed) }
        }
      }
    }
    try check(epoch)
    try await setDescription(offer, local: true, epoch: epoch)
    try check(epoch)
    if peer.iceGatheringState == .complete, let sdp = peer.localDescription?.sdp { return sdp }
    return try await withCheckedThrowingContinuation { continuation in self.iceWaiter = continuation }
  }
  private func setDescription(_ description: RTCSessionDescription, local: Bool, epoch: Int) async throws {
    try check(epoch)
    guard let peer else { throw LiveVoiceFailure.cancelled }
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      self.descriptionWaiter = continuation
      let finished: (Error?) -> Void = { [weak self] error in
        Task { @MainActor in
          guard let self, peer === self.peer, let waiter = self.descriptionWaiter else { return }
          self.descriptionWaiter = nil
          if let error { waiter.resume(throwing: error) } else { waiter.resume() }
        }
      }
      if local { peer.setLocalDescription(description, completionHandler: finished) }
      else { peer.setRemoteDescription(description, completionHandler: finished) }
    }
  }
  private func poll(id: String, epoch: Int, credential: LiveVoiceCredential) {
    pollTask = Task { [weak self] in
      guard let self else { return }
      while self.policy.current(epoch), !Task.isCancelled {
        do {
          let status = try await self.http.request("/api/voice/v1/sessions/" + id, credential: credential)
          try self.check(epoch)
          guard status["session_id"] as? String == id,
            status["conversation_id"] as? String == self.conversationID else { throw LiveVoiceFailure.protocol_mismatch }
          if let expiry = status["expires_at"] as? String, let date = LiveVoiceValidation.parseDate(expiry), date <= Date() {
            self.end(.closed); return
          }
          self.backendConnected = status["backend_connected"] as? Bool == true
          self.pendingDecision = status["pending_decision"] ?? NSNull()
          self.updates = Array((status["updates"] as? [[String: Any]] ?? []).suffix(20))
          if let terminal = LiveVoicePolicy.terminalServerState(status["state"] as? String) {
            self.end(terminal, reason: terminal == .closed ? nil : terminal == .interrupted ? "interrupted" : "connection_failed"); return
          }
          self.publish()
          try await Task.sleep(nanoseconds: 2_000_000_000)
        } catch {
          if self.policy.current(epoch), !Task.isCancelled { self.end(.error, reason: (error as? LiveVoiceFailure)?.rawValue ?? "server_unavailable") }
          return
        }
      }
    }
  }
  func setMuted(_ value: Bool) {
    muted = value; microphone?.isEnabled = started && !value; publish()
  }
  func stopSpeaking() {
    guard policy.active, sessionID != nil else { return }
    queuedStopGeneration = playback.stop(); speakers.forEach { $0.isEnabled = false }
    drainStopControls()
  }
  private func drainStopControls() {
    guard !stopRequestInFlight, policy.active, let control = queuedStopGeneration,
      let id = sessionID, let credential else { return }
    queuedStopGeneration = nil; stopRequestInFlight = true
    let epoch = policy.epoch
    Task { [weak self] in
      do {
        guard let self else { return }
        let result = try await self.http.request("/api/voice/v1/sessions/" + id + "/stop-speaking", method: "POST", body: ["request_id": UUID().uuidString.lowercased()], credential: credential)
        guard self.policy.current(epoch) else { return }
        guard let serverEpoch = result["playback_epoch"] as? Int, serverEpoch >= 0 else { throw LiveVoiceFailure.protocol_mismatch }
        if self.playback.acknowledge(generation: control, epoch: serverEpoch) {
          self.speakers.forEach { $0.isEnabled = !self.playback.suppressed }
        }
      }
      catch {
        guard let self, self.policy.current(epoch) else { return }
        self.end(.error, reason: (error as? LiveVoiceFailure)?.rawValue ?? "server_unavailable"); return
      }
      guard let self, self.policy.current(epoch) else { return }
      self.stopRequestInFlight = false; self.drainStopControls()
    }
  }
  func end(_ state: LiveVoicePolicy.State = .closed, reason: String? = nil) {
    let id = sessionID; let originalCredential = credential
    policy.end(state); self.reason = reason; started = false
    stopRequestInFlight = false; queuedStopGeneration = nil
    startTask?.cancel(); startTask = nil; pollTask?.cancel(); pollTask = nil
    deadline?.cancel(); deadline = nil
    connectivityDeadline?.cancel(); connectivityDeadline = nil
    iceWaiter?.resume(throwing: LiveVoiceFailure.cancelled); iceWaiter = nil
    offerWaiter?.resume(throwing: LiveVoiceFailure.cancelled); offerWaiter = nil
    descriptionWaiter?.resume(throwing: LiveVoiceFailure.cancelled); descriptionWaiter = nil
    microphone?.isEnabled = false; speakers.forEach { $0.isEnabled = false }
    channel?.delegate = nil; channel?.close(); channel = nil
    peer?.delegate = nil; peer?.close(); peer = nil; microphone = nil; speakers = []
    if audioConfigured, VoiceAudioLease.shared.owns(leaseOwner) {
      let rtcAudio = RTCAudioSession.sharedInstance(); rtcAudio.isAudioEnabled = false
      releasingAudio = true
      if audioActive {
        rtcAudio.lockForConfiguration()
        try? rtcAudio.setActive(false)
        rtcAudio.unlockForConfiguration()
      }
      awaitAudioRelease()
    } else if releasingAudio {
      awaitAudioRelease()
    } else {
      VoiceAudioLease.shared.release(leaseOwner)
    }
    audioActive = false; audioConfigured = false
    sessionID = nil; credential = nil; backendConnected = false; pendingDecision = NSNull(); publish()
    if let id, let originalCredential { closeRemote(id, credential: originalCredential) }
  }
  private func awaitAudioRelease() {
    guard releasingAudio else { return }
    if !RTCAudioSession.sharedInstance().isActive {
      do {
        // SDK bookkeeping alone is insufficient if native deactivation failed.
        // This verifies OS deactivation while the old owner still holds audio.
        try AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        releasingAudio = false; releaseDeadline?.cancel(); releaseDeadline = nil
        VoiceAudioLease.shared.release(leaseOwner)
        return
      } catch { reason = "audio_failed" }
    }
    // The SDK can unconfigure asynchronously. Keep ownership until its active
    // count is balanced; a stale deactivation must never hit a new recorder.
    if releaseDeadline == nil {
      releaseDeadline = Task { [weak self] in
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        guard !Task.isCancelled, let self, self.releasingAudio else { return }
        if !RTCAudioSession.sharedInstance().isActive { self.awaitAudioRelease(); self.publish() }
        else { self.reason = "audio_busy"; self.publish() }
        // Fail closed while the SDK remains active. Its later deactivation
        // callback releases the lease; elapsed time never grants ownership.
      }
    }
  }
  nonisolated func audioSession(_ session: RTCAudioSession, didSetActive active: Bool) {
    guard !active else { return }
    Task { @MainActor [weak self] in
      guard let self, self.releasingAudio else { return }
      self.awaitAudioRelease(); self.publish()
    }
  }
  private func closeRemote(_ id: String, credential: LiveVoiceCredential) {
    Task { [http] in
      _ = try? await http.request("/api/voice/v1/sessions/" + id + "/close", method: "POST",
        body: ["request_id": UUID().uuidString.lowercased()], credential: credential)
    }
  }
  // Data-channel input is observation only. No response.create, tool result,
  // approval or daemon action can originate from this native client.
  nonisolated func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
    Task { @MainActor [weak self] in self?.receive(dataChannel, buffer: buffer) }
  }
  private func receive(_ dataChannel: RTCDataChannel, buffer: RTCDataBuffer) {
    guard dataChannel === channel, !buffer.isBinary, buffer.data.count <= 262144,
      let event = try? JSONSerialization.jsonObject(with: buffer.data) as? [String: Any],
      let type = event["type"] as? String, policy.active else { return }
    let epoch = policy.epoch
    if type == "session.created" || type == "session.updated" { return }
    if type == "input_audio_buffer.speech_started" {
      _ = policy.transition(.listening, epoch: epoch)
    } else if type == "output_audio_buffer.started" {
      _ = policy.transition(.speaking, epoch: epoch)
    } else if type == "output_audio_buffer.stopped" || type == "output_audio_buffer.cleared" {
      _ = policy.transition(.listening, epoch: epoch)
    } else if type == "response.created", playback.suppressed {
      let response = event["response"] as? [String: Any]
      let metadata = response?["metadata"] as? [String: Any]
      playback.observeResponse(epoch: metadata?["voice_playback_epoch"] as? String)
      speakers.forEach { $0.isEnabled = !playback.suppressed }
    } else if type == "error" {
      // Realtime errors can be recoverable (for example cancelling an already
      // ended response). The home controller owns fatal provider health.
      return
    }
    publish()
  }
  nonisolated func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
    Task { @MainActor [weak self] in self?.channelStateChanged(dataChannel) }
  }
  private func channelStateChanged(_ dataChannel: RTCDataChannel) {
    guard dataChannel === channel, policy.active else { return }
    if dataChannel.readyState == .open {
      // Server creates/attaches/configures its sideband before returning SDP.
      started = true; deadline?.cancel(); deadline = nil
      RTCAudioSession.sharedInstance().isAudioEnabled = true
      microphone?.isEnabled = !muted
      _ = policy.transition(.listening, epoch: policy.epoch); publish()
    } else if dataChannel.readyState == .closed { end(.error, reason: "connection_failed") }
  }
  nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
  nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
    Task { @MainActor [weak self] in
      guard let self, peerConnection === self.peer else { return }
      self.speakers.append(contentsOf: stream.audioTracks); stream.audioTracks.forEach { $0.isEnabled = !self.playback.suppressed }
    }
  }
  nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
  nonisolated func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
  nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
    Task { @MainActor [weak self] in
      guard let self, peerConnection === self.peer, self.policy.active else { return }
      if [.failed, .closed].contains(newState) { self.end(.interrupted, reason: "connection_failed"); return }
      if newState == .disconnected, self.connectivityDeadline == nil {
        let epoch = self.policy.epoch
        _ = self.policy.transition(.connecting, epoch: epoch); self.publish()
        self.connectivityDeadline = Task { [weak self] in
          try? await Task.sleep(nanoseconds: 5_000_000_000)
          guard !Task.isCancelled, let self, self.policy.current(epoch),
            peerConnection === self.peer, peerConnection.iceConnectionState == .disconnected else { return }
          self.end(.interrupted, reason: "connection_failed")
        }
      } else if newState == .connected || newState == .completed {
        self.connectivityDeadline?.cancel(); self.connectivityDeadline = nil
        if self.started { _ = self.policy.transition(.listening, epoch: self.policy.epoch); self.publish() }
      }
    }
  }
  nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
    Task { @MainActor [weak self] in
      guard let self, peerConnection === self.peer, newState == .complete, let sdp = peerConnection.localDescription?.sdp else { return }
      self.iceWaiter?.resume(returning: sdp); self.iceWaiter = nil
    }
  }
  nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
  nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
  nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
    Task { @MainActor [weak self] in
      guard let self, peerConnection === self.peer, self.channel == nil else { return }
      self.channel = dataChannel; self.channel?.delegate = self
    }
  }
  nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams: [RTCMediaStream]) {
    Task { @MainActor [weak self] in
      guard let self, peerConnection === self.peer, let track = rtpReceiver.track as? RTCAudioTrack else { return }
      self.speakers.append(track); track.isEnabled = !self.playback.suppressed
    }
  }
}
