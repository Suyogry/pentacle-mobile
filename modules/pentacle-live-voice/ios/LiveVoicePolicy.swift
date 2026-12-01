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

/// Every asynchronous callback must retain and check the epoch. Ending or
/// reconfiguring invalidates permission, SDP, HTTP and provider callbacks alike.
public struct LiveVoicePolicy {
  public enum State: String { case idle, starting, connecting, listening, speaking, interrupted, closed, error }
  public private(set) var epoch = 0
  public private(set) var state: State = .idle
  public init() {}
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
