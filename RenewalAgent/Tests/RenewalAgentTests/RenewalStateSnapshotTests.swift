import Foundation
import XCTest
@testable import RenewalAgent

final class RenewalStateSnapshotTests: XCTestCase {
    func testInterruptedAttemptRemainsBlockedAfterRoundTrip() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        var state = RenewalState(expiry: now)
        state.recordAttempt(at: now)
        let data = try JSONEncoder().encode(RenewalStateSnapshot(state: state))
        let restored = try JSONDecoder().decode(RenewalStateSnapshot.self, from: data).restore()
        XCTAssertEqual(restored, state)
        XCTAssertEqual(restored.decision(using: RenewalPolicy(), now: now, deviceAvailable: true),
                       .verificationRequired)
    }

    func testUnknownVersionIsRejected() throws {
        let data = Data(#"{"version":2,"pendingVerification":false}"#.utf8)
        let snapshot = try JSONDecoder().decode(RenewalStateSnapshot.self, from: data)
        XCTAssertThrowsError(try snapshot.restore()) {
            XCTAssertEqual($0 as? RenewalSnapshotError, .unsupportedVersion)
        }
    }

    func testPendingAttemptWithoutDateIsRejected() throws {
        let data = Data(#"{"version":1,"pendingVerification":true}"#.utf8)
        let snapshot = try JSONDecoder().decode(RenewalStateSnapshot.self, from: data)
        XCTAssertThrowsError(try snapshot.restore()) {
            XCTAssertEqual($0 as? RenewalSnapshotError, .inconsistentState)
        }
    }

    func testCorruptOrIncompleteDataIsRejected() {
        for value in ["not-json", #"{"version":1}"#] {
            XCTAssertThrowsError(try JSONDecoder().decode(RenewalStateSnapshot.self,
                                                          from: Data(value.utf8)))
        }
    }
}
