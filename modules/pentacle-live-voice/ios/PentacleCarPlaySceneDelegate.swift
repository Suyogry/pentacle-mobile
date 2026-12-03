import CarPlay
import UIKit

/// Only state and explicit controls appear in the car. Query/agent result text
/// is spoken and stays in the ordinary phone/desktop transcript.
@objc(PentacleCarPlaySceneDelegate)
@MainActor public final class PentacleCarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
  private var controller: CPInterfaceController?
  private var voice: CPVoiceControlTemplate?
  private var observer: NSObjectProtocol?
  private var setupError: String?
  public func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
    controller = interfaceController
    observer = NotificationCenter.default.addObserver(forName: LiveVoiceSession.changed, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.refresh() }
    }
    showStart()
  }
  private func showStart() {
    let session = LiveVoiceSession.shared
    let snapshot = session.snapshot()
    let configured = snapshot["configured"] as? Bool == true
    let trouble = setupError ?? (snapshot["reason"] is String ? "Check the home server or open Pentacle on your iPhone." : nil)
    let unavailable = snapshot["reason"] as? String == "conversation_unavailable"
    let start = CPListItem(text: configured ? (unavailable ? "Start a new conversation" : "Talk to Pentacle") : "Set up voice on your iPhone", detailText: unavailable ? "Your accepted tasks keep running." : trouble)
    start.isEnabled = configured && session.enabled && (snapshot["audio_releasing"] as? Bool != true)
    start.handler = { [weak self] _, completion in
      defer { completion() }
      guard let self else { return }
      do { try session.start(); self.setupError = nil; self.showVoice() }
      catch { self.setupError = "Open Pentacle on your iPhone to check voice setup."; self.showStart() }
    }
    // Connecting a car, restoring a scene or launching iOS never starts a paid
    // session/microphone. The operator selects this explicit Start action.
    let list = CPListTemplate(title: "Pentacle", sections: [CPListSection(items: [start])])
    controller?.setRootTemplate(list, animated: false, completion: nil)
    if session.active { showVoice() }
  }
  private func showVoice() {
    let states = ["starting", "connecting", "listening", "muted", "speaking", "interrupted", "closed", "error"].map { name in
      CPVoiceControlState(identifier: name, titleVariants: [label(name)], image: UIImage(systemName: "waveform"), repeats: false)
    }
    let template = CPVoiceControlTemplate(voiceControlStates: states)
    if #available(iOS 27.0, *) {
      template.trailingNavigationBarButtons = [
        CPBarButton(title: "Mute") { _ in
          let muted = LiveVoiceSession.shared.snapshot()["muted"] as? Bool == true
          LiveVoiceSession.shared.setMuted(!muted)
        },
        CPBarButton(title: "End") { _ in LiveVoiceSession.shared.end() }
      ]
    }
    voice = template; controller?.setRootTemplate(template, animated: true, completion: nil); refresh()
  }
  private func label(_ state: String) -> String {
    switch state {
    case "starting", "connecting": return "Connecting to Pentacle"
    case "listening": return "Listening"
    case "muted": return "Microphone muted"
    case "speaking": return "Pentacle is speaking"
    case "interrupted": return "Conversation interrupted"
    case "error": return "Connection unavailable"
    default: return "Conversation ended"
    }
  }
  private func refresh() {
    guard let voice else { showStart(); return }
    let snapshot = LiveVoiceSession.shared.snapshot()
    let state = snapshot["state"] as? String ?? "closed"
    if state == "idle" || state == "closed" || state == "interrupted" || state == "error" {
      self.voice = nil; showStart(); return
    }
    let muted = snapshot["muted"] as? Bool == true
    if #available(iOS 27.0, *) { voice.trailingNavigationBarButtons.first?.title = muted ? "Unmute" : "Mute" }
    voice.activateVoiceControlState(withIdentifier: state == "listening" && muted ? "muted" : state)
  }
  public func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil; voice = nil; controller = nil
    LiveVoiceSession.shared.end()
  }
}
