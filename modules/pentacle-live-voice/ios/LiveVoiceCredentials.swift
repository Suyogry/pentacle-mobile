import Foundation
import Security

struct LiveVoiceCredential {
  let origin: URL
  let token: String
  var authMode: String { token.isEmpty ? "tailscale" : "token" }
}

enum LiveVoiceFailure: String, Error, LocalizedError {
  case disabled, setup_required, invalid_origin, invalid_token, keychain_unavailable,
       foreground_required, microphone_denied, audio_busy, audio_failed,
       server_unavailable, unauthorized, server_not_ready, protocol_mismatch, conversation_unavailable,
       connection_failed, connection_timeout, interrupted, cancelled
  var errorDescription: String? { rawValue }
}

/// Server response checks the session applies, kept free of WebRTC so the
/// portable runner can check them against a captured server contract.
extension LiveVoiceValidation {
  static func requireReady(_ status: [String: Any]) throws {
    guard status["protocol"] as? Int == 1 else { throw LiveVoiceFailure.protocol_mismatch }
    guard status["enabled"] as? Bool == true, status["ready"] as? Bool == true else { throw LiveVoiceFailure.server_not_ready }
  }
  static func requireSession(_ status: [String: Any], id: String, conversation: String?) throws {
    guard status["session_id"] as? String == id,
      status["conversation_id"] as? String == conversation else { throw LiveVoiceFailure.protocol_mismatch }
  }
  static func stopEpoch(_ result: [String: Any]) throws -> Int {
    guard let epoch = result["playback_epoch"] as? Int, epoch >= 0 else { throw LiveVoiceFailure.protocol_mismatch }
    return epoch
  }
}

enum LiveVoiceCredentials {
  private static var service: String { (Bundle.main.bundleIdentifier ?? "pentacle") + ".voice-host" }
  private static var query: [String: Any] {
    [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
     kSecAttrAccount as String: "voice-v1"]
  }
  static func load() throws -> LiveVoiceCredential {
    var request = query; request[kSecReturnData as String] = true
    var result: CFTypeRef?
    let status = SecItemCopyMatching(request as CFDictionary, &result)
    guard status == errSecSuccess, let data = result as? Data,
      let saved = try? JSONSerialization.jsonObject(with: data) as? [String: String],
      let origin = saved["origin"].flatMap(LiveVoiceValidation.origin), let token = saved["token"] else {
      throw status == errSecItemNotFound ? LiveVoiceFailure.setup_required : .keychain_unavailable
    }
    return LiveVoiceCredential(origin: origin, token: token)
  }
  static func save(origin value: String, token: String, useTailnetIdentity: Bool = false) throws {
    guard let origin = LiveVoiceValidation.origin(value) else { throw LiveVoiceFailure.invalid_origin }
    guard useTailnetIdentity || !token.isEmpty, token.utf8.count <= 4096,
      token.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else { throw LiveVoiceFailure.invalid_token }
    let data = try JSONSerialization.data(withJSONObject: ["origin": origin.absoluteString, "token": useTailnetIdentity ? "" : token])
    let update: [String: Any] = [kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
    let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
    if status == errSecItemNotFound {
      var item = query; update.forEach { item[$0.key] = $0.value }
      guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw LiveVoiceFailure.keychain_unavailable }
    } else if status != errSecSuccess { throw LiveVoiceFailure.keychain_unavailable }
  }
  static func clear() throws {
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else { throw LiveVoiceFailure.keychain_unavailable }
  }
}

/// TLS remains platform-validated. Never follow even same-host redirects with a
/// setup credential; authenticate only the fixed voice API beneath the origin.
final class LiveVoiceHTTP: NSObject, URLSessionTaskDelegate {
  private let configuration: URLSessionConfiguration
  init(configuration: URLSessionConfiguration = .ephemeral) { self.configuration = configuration; super.init() }
  private lazy var session: URLSession = {
    let config = configuration
    config.httpCookieStorage = nil; config.httpShouldSetCookies = false
    config.urlCache = nil; config.timeoutIntervalForRequest = 20
    config.timeoutIntervalForResource = 40
    return URLSession(configuration: config, delegate: self, delegateQueue: nil)
  }()
  func urlSession(_ session: URLSession, task: URLSessionTask,
                  willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(nil)
  }
  func request(_ path: String, method: String = "GET", body: [String: Any]? = nil,
               credential: LiveVoiceCredential) async throws -> [String: Any] {
    guard path.hasPrefix("/api/voice/v1/"), !path.contains(".."), !path.contains("?"),
      let url = URL(string: path, relativeTo: credential.origin)?.absoluteURL,
      url.scheme == credential.origin.scheme, url.host == credential.origin.host,
      url.port == credential.origin.port else { throw LiveVoiceFailure.invalid_origin }
    var request = URLRequest(url: url); request.httpMethod = method
    if !credential.token.isEmpty { request.setValue("Bearer " + credential.token, forHTTPHeaderField: "Authorization") }
    request.setValue("native", forHTTPHeaderField: "X-Pentacle-Client")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let body {
      request.httpBody = try JSONSerialization.data(withJSONObject: body)
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    let (bytes, response) = try await session.bytes(for: request)
    defer { bytes.task.cancel() }
    guard let response = response as? HTTPURLResponse else { throw LiveVoiceFailure.server_unavailable }
    if response.statusCode == 401 || response.statusCode == 403 { throw LiveVoiceFailure.unauthorized }
    guard response.expectedContentLength <= 524288 else { throw LiveVoiceFailure.protocol_mismatch }
    var data = Data()
    for try await byte in bytes {
      guard data.count < 524288 else { throw LiveVoiceFailure.protocol_mismatch }
      data.append(byte)
    }
    let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    if response.statusCode == 404, result?["error"] as? String == "voice_conversation_unavailable" {
      throw LiveVoiceFailure.conversation_unavailable
    }
    guard response.statusCode >= 200 && response.statusCode < 300 else { throw LiveVoiceFailure.server_unavailable }
    guard let result else {
      throw LiveVoiceFailure.protocol_mismatch
    }
    return result
  }
}
