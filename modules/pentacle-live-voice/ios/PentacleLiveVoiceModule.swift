import ExpoModulesCore
import Foundation

public class PentacleLiveVoiceModule: Module {
  private var observer: NSObjectProtocol?
  public func definition() -> ModuleDefinition {
    Name("PentacleLiveVoice")
    Events("stateChanged")
    OnCreate {
      self.observer = NotificationCenter.default.addObserver(forName: LiveVoiceSession.changed, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.sendEvent("stateChanged", LiveVoiceSession.shared.snapshot()) }
      }
    }
    AsyncFunction("getState") { () -> [String: Any] in
      MainActor.assumeIsolated { LiveVoiceSession.shared.snapshot() }
    }.runOnQueue(.main)
    AsyncFunction("configure") { (origin: String, token: String, useTailnetIdentity: Bool) throws -> [String: Any] in
      try MainActor.assumeIsolated {
        try LiveVoiceSession.shared.configure(origin: origin, token: token, useTailnetIdentity: useTailnetIdentity)
        return LiveVoiceSession.shared.snapshot()
      }
    }.runOnQueue(.main)
    AsyncFunction("forget") { () throws -> [String: Any] in
      try MainActor.assumeIsolated { try LiveVoiceSession.shared.forget(); return LiveVoiceSession.shared.snapshot() }
    }.runOnQueue(.main)
    AsyncFunction("start") { () throws -> [String: Any] in
      try MainActor.assumeIsolated { try LiveVoiceSession.shared.start(); return LiveVoiceSession.shared.snapshot() }
    }.runOnQueue(.main)
    AsyncFunction("end") { () -> [String: Any] in
      MainActor.assumeIsolated { LiveVoiceSession.shared.end(); return LiveVoiceSession.shared.snapshot() }
    }.runOnQueue(.main)
    AsyncFunction("setMuted") { (muted: Bool) -> [String: Any] in
      MainActor.assumeIsolated { LiveVoiceSession.shared.setMuted(muted); return LiveVoiceSession.shared.snapshot() }
    }.runOnQueue(.main)
    AsyncFunction("stopSpeaking") { () -> [String: Any] in
      MainActor.assumeIsolated { LiveVoiceSession.shared.stopSpeaking(); return LiveVoiceSession.shared.snapshot() }
    }.runOnQueue(.main)
    OnDestroy {
      if let observer = self.observer { NotificationCenter.default.removeObserver(observer) }
      self.observer = nil
      // Native session belongs to the app/CarPlay, not the lifetime of a JS
      // module or screen. Explicit end, interruption and expiry own cleanup.
    }
  }
}
