import Foundation
import XCTest
@testable import VoiceCapturePolicy

final class VoiceAudioLeaseTests: XCTestCase {
  func testExclusiveOwnershipAndStaleCleanup() {
    let lease = VoiceAudioLease()
    XCTAssertTrue(lease.acquire("retained:a"))
    XCTAssertFalse(lease.acquire("live:b"))
    XCTAssertFalse(lease.release("live:b"))
    XCTAssertTrue(lease.owns("retained:a"))
    XCTAssertTrue(lease.release("retained:a"))
    XCTAssertTrue(lease.acquire("live:b"))
    XCTAssertFalse(lease.release("retained:a"))
    XCTAssertTrue(lease.owns("live:b"))
  }
  func testConcurrentAdmissionHasOneWinner() {
    let lease = VoiceAudioLease()
    let results = NSLock(); var winners = [Int]()
    DispatchQueue.concurrentPerform(iterations: 32) { index in
      if lease.acquire("owner-\(index)") { results.lock(); winners.append(index); results.unlock() }
    }
    XCTAssertEqual(winners.count, 1)
    XCTAssertFalse(lease.acquire(""))
  }
  func testInterruptedFinalizationReleasesLeaseWhilePausedCaptureRetainsIt() {
    let lease = VoiceAudioLease(); XCTAssertTrue(lease.acquire("retained"))
    var capture = VoiceCapturePolicy()
    _ = capture.handle(.init("start", recordingId: "take", admission: 0))
    var ready = VoiceCapturePolicy.Event("startReady"); ready.sessionActive = true
    _ = capture.handle(ready); _ = capture.handle(.init("pause", recordingId: "take"))
    XCTAssertTrue(capture.retainsAudioLease); XCTAssertFalse(lease.acquire("live"))
    _ = capture.handle(.init("mediaReset")); _ = capture.handle(.init("stop", recordingId: "take"))
    XCTAssertEqual(capture.state, .interrupted); XCTAssertFalse(capture.retainsAudioLease)
    if !capture.retainsAudioLease { lease.release("retained") }
    XCTAssertTrue(lease.acquire("live"))
  }
}
