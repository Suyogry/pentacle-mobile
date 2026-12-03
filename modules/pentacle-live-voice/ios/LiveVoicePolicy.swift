import Foundation

public enum LiveVoiceValidation {
  public static let maximumSDPBytes = 65536
  /// Setup accepts one HTTPS origin, never a URL with credentials or a path.
  public static func origin(_ value: String) -> URL? {
    guard value.utf8.count <= 2048, let components = URLComponents(string: value),
      components.scheme == "https", let host = components.host, !host.isEmpty,
      components.user == nil, components.password == nil,
      components.query == nil, components.fragment == nil,
      components.path.isEmpty || components.path == "/",
      components.port == nil || (1...65535).contains(components.port!),
      !value.contains("\\"), !value.contains(where: { $0.isWhitespace || $0.isNewline }) else { return nil }
    var normalized = components; normalized.path = ""; normalized.host = host.lowercased()
    return normalized.url
  }
  public static func identifier(_ value: String) -> Bool { UUID(uuidString: value) != nil }
  public static func sessionAnswer(_ value: [String: Any], now: Date = Date()) -> Bool {
    guard value["protocol"] as? Int == 1,
      let id = value["session_id"] as? String, identifier(id),
      let conversation = value["conversation_id"] as? String, identifier(conversation),
      let sdp = value["sdp"] as? String, sdp.hasPrefix("v=0"), sdp.utf8.count <= maximumSDPBytes,
      let expiry = value["expires_at"] as? String,
      let date = parseDate(expiry), date > now else { return false }
    return true
  }
  public static func parseDate(_ value: String) -> Date? {
    let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
  }
}

/// A continuation belongs to the currently paired authorization grant. Explicit
/// pairing/forgetting retires all owned keys, including the legacy origin-only
/// format. Ordinary audio end/restart deliberately leaves this store intact.
public final class LiveVoiceContinuationStore {
  private static let prefix = "pentacle.voice.conversation."
  private let defaults: UserDefaults
  public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
  private func key(_ origin: URL) -> String { Self.prefix + origin.absoluteString }
  public func load(origin: URL) -> String? {
    guard let value = defaults.string(forKey: key(origin)), LiveVoiceValidation.identifier(value) else { return nil }
    return value
  }
  @discardableResult public func remember(_ conversation: String, origin: URL) -> Bool {
    guard LiveVoiceValidation.identifier(conversation) else { return false }
    defaults.set(conversation, forKey: key(origin)); return true
  }
  public func clear(origin: URL) { defaults.removeObject(forKey: key(origin)) }
  public func resetPairing() {
    for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.prefix) {
      defaults.removeObject(forKey: key)
    }
  }
}

/// Every asynchronous callback must retain and check the epoch. Ending or
/// reconfiguring invalidates permission, SDP, HTTP and provider callbacks alike.
public struct LiveVoicePolicy {
  public enum State: String { case idle, starting, connecting, listening, speaking, interrupted, closed, error }
  public private(set) var epoch = 0
  public private(set) var state: State = .idle
  public init() {}
  public static func terminalServerState(_ value: String?) -> State? {
    switch value {
    case "closed": return .closed
    case "interrupted": return .interrupted
    case "error": return .error
    default: return nil
    }
  }
  public var active: Bool { [.starting, .connecting, .listening, .speaking].contains(state) }
  public mutating func begin() -> Int? {
    guard !active else { return nil }
    epoch += 1; state = .starting; return epoch
  }
  public func current(_ candidate: Int) -> Bool { candidate == epoch && active }
  @discardableResult public mutating func transition(_ next: State, epoch candidate: Int) -> Bool {
    guard current(candidate), [.connecting, .listening, .speaking].contains(next) else { return false }
    state = next; return true
  }
  public mutating func end(_ next: State = .closed) { epoch += 1; state = next }
}

/// Playback may resume after Stop only when its current control is acknowledged
/// and a new server-issued response belongs to that acknowledged playback epoch.
/// Response arrival timing and user/noise detection never grant playback alone.
public struct LiveVoicePlaybackFence {
  public private(set) var suppressed = false
  private var generation = 0
  private var acknowledgedEpoch: Int?
  private var candidateEpoch: Int?
  public init() {}
  public mutating func stop() -> Int {
    generation += 1; suppressed = true; acknowledgedEpoch = nil; candidateEpoch = nil
    return generation
  }
  public mutating func acknowledge(generation candidate: Int, epoch: Int) -> Bool {
    guard generation > 0, candidate == generation, epoch >= 0 else { return false }
    acknowledgedEpoch = epoch; update(); return true
  }
  public mutating func observeResponse(epoch value: String?) {
    guard suppressed, let value, !value.isEmpty, value.utf8.count <= 16,
      value.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }), let epoch = Int(value),
      epoch <= 9_007_199_254_740_991 else { return }
    candidateEpoch = max(candidateEpoch ?? 0, epoch); update()
  }
  private mutating func update() {
    if let acknowledgedEpoch, let candidateEpoch, candidateEpoch >= acknowledgedEpoch { suppressed = false }
  }
}
