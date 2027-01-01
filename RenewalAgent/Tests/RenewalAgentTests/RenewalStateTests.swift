import Foundation
import XCTest
@testable import RenewalAgent

final class RenewalStateTests: XCTestCase {
    func testInterruptedAttemptRequiresVerificationBeforeRetry() {
        let expiry = Date(timeIntervalSince1970: 1_000)
        var state = RenewalState(expiry: expiry)
        state.recordAttempt(at: Date(timeIntervalSince1970: 900))
        let policy = RenewalPolicy(leadTime: 120, retryInterval: 30)
        XCTAssertEqual(state.decision(using: policy, now: Date(timeIntervalSince1970: 901),
                                      deviceAvailable: true),
                       .verificationRequired)
        XCTAssertEqual(state.expiry, expiry)
        XCTAssertTrue(state.recordVerifiedCurrentExpiry(expiry))
        XCTAssertEqual(state.decision(using: policy, now: Date(timeIntervalSince1970: 901),
                                      deviceAvailable: true), .waitUntil(Date(timeIntervalSince1970: 930)))
    }

    func testSuccessRequiresAttemptAndFutureVerifiedExpiry() {
        let now = Date(timeIntervalSince1970: 900)
        var state = RenewalState(expiry: Date(timeIntervalSince1970: 1_000))
        XCTAssertFalse(state.recordSuccess(verifiedExpiry: Date(timeIntervalSince1970: 2_000), at: now))
        state.recordAttempt(at: now)
        let before = state
        XCTAssertFalse(state.recordSuccess(verifiedExpiry: now, at: now))
        XCTAssertEqual(state, before)
        XCTAssertTrue(state.recordSuccess(verifiedExpiry: Date(timeIntervalSince1970: 2_000), at: now))
        XCTAssertNil(state.lastAttempt)
        XCTAssertEqual(state.expiry, Date(timeIntervalSince1970: 2_000))
    }

    func testSuccessCannotPrecedeAttempt() {
        let now = Date(timeIntervalSince1970: 900)
        var state = RenewalState(expiry: nil, lastAttempt: now.addingTimeInterval(1), pendingVerification: true)
        let before = state
        XCTAssertFalse(state.recordSuccess(verifiedExpiry: now.addingTimeInterval(100), at: now))
        XCTAssertEqual(state, before)
    }

    func testVerifiedAbsenceRequiresExpiryInsteadOfStarting() {
        let now = Date(timeIntervalSince1970: 900)
        var state = RenewalState(expiry: now)
        state.recordAttempt(at: now)
        XCTAssertTrue(state.recordVerifiedCurrentExpiry(nil))
        XCTAssertEqual(state.decision(using: RenewalPolicy(), now: now, deviceAvailable: true), .missingExpiry)
        XCTAssertFalse(state.recordVerifiedCurrentExpiry(nil))
    }
}
