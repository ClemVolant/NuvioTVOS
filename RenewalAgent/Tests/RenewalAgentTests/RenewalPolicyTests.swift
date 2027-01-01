import Foundation
import XCTest
@testable import RenewalAgent

final class RenewalPolicyTests: XCTestCase {
    let policy = RenewalPolicy(leadTime: 120, retryInterval: 30)
    let expiry = Date(timeIntervalSince1970: 1_000)

    func testMissingExpiryDoesNotStart() {
        XCTAssertEqual(policy.evaluate(now: expiry, expiry: nil, lastAttempt: nil,
                                       deviceAvailable: true), .missingExpiry)
    }

    func testWaitsUntilLeadTime() {
        XCTAssertEqual(policy.evaluate(now: Date(timeIntervalSince1970: 879), expiry: expiry,
                                       lastAttempt: nil, deviceAvailable: true),
                       .waitUntil(Date(timeIntervalSince1970: 880)))
    }

    func testBecomesReadyAtBoundaryAndAfterExpiry() {
        for timestamp in [880.0, 1_001.0] {
            XCTAssertEqual(policy.evaluate(now: Date(timeIntervalSince1970: timestamp),
                                           expiry: expiry, lastAttempt: nil,
                                           deviceAvailable: true), .ready)
        }
    }

    func testUnavailableDeviceWaitsAndCanResume() {
        let now = Date(timeIntervalSince1970: 900)
        XCTAssertEqual(policy.evaluate(now: now, expiry: expiry, lastAttempt: nil,
                                       deviceAvailable: false), .retryWhenDeviceAvailable)
        XCTAssertEqual(policy.evaluate(now: now, expiry: expiry, lastAttempt: nil,
                                       deviceAvailable: true), .ready)
    }

    func testFailedAttemptWaitsForRetryInterval() {
        let attempt = Date(timeIntervalSince1970: 900)
        XCTAssertEqual(policy.evaluate(now: Date(timeIntervalSince1970: 929), expiry: expiry,
                                       lastAttempt: attempt, deviceAvailable: true),
                       .waitUntil(Date(timeIntervalSince1970: 930)))
        XCTAssertEqual(policy.evaluate(now: Date(timeIntervalSince1970: 930), expiry: expiry,
                                       lastAttempt: attempt, deviceAvailable: true), .ready)
    }
}
