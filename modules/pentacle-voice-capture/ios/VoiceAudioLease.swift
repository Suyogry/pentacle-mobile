import Foundation

/// One process-wide owner of microphone/audio-session mutations. A paused retained
/// take keeps ownership until stop/discard, so another surface cannot steal it.
public final class VoiceAudioLease {
  public static let shared = VoiceAudioLease()
  private let lock = NSRecursiveLock()
  private var owner: String?
  public init() {}
  public func acquire(_ candidate: String) -> Bool {
    lock.lock(); defer { lock.unlock() }
    guard !candidate.isEmpty, owner == nil || owner == candidate else { return false }
    owner = candidate; return true
  }
  public func owns(_ candidate: String) -> Bool {
    lock.lock(); defer { lock.unlock() }; return owner == candidate
  }
  @discardableResult public func release(_ candidate: String) -> Bool {
    lock.lock(); defer { lock.unlock() }
    guard owner == candidate else { return false }
    owner = nil; return true
  }
}
