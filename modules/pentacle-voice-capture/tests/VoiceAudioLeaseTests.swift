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
}
