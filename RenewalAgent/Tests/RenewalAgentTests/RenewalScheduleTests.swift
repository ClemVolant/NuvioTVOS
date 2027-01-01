import Foundation
import XCTest
@testable import RenewalAgent

final class RenewalScheduleTests: XCTestCase {
    private let planner = RenewalSchedulePlanner(
        policy: RenewalPolicy(leadTime: 120, retryInterval: 30), deviceCheckInterval: 60)
    private let expiry = Date(timeIntervalSince1970: 1_000)

    func testMissingExpiryNeedsInput() {
        XCTAssertEqual(planner.plan(state: RenewalState(expiry: nil), now: expiry,
                                    deviceAvailable: true), .expiryRequired)
    }

    func testSchedulesLeadTime() {
        XCTAssertEqual(planner.plan(state: RenewalState(expiry: expiry),
                                    now: Date(timeIntervalSince1970: 800), deviceAvailable: false),
                       .checkAt(Date(timeIntervalSince1970: 880)))
    }

    func testDeviceUnavailabilityHasFallbackAndCanResume() {
        let now = Date(timeIntervalSince1970: 900)
        let state = RenewalState(expiry: expiry)
        XCTAssertEqual(planner.plan(state: state, now: now, deviceAvailable: false),
                       .waitForDevice(fallback: Date(timeIntervalSince1970: 960)))
        XCTAssertEqual(planner.plan(state: state, now: now, deviceAvailable: true), .checkNow)
    }

    func testDeviceEventDoesNotBypassRetryDelay() {
        let state = RenewalState(expiry: expiry, lastAttempt: Date(timeIntervalSince1970: 900))
        XCTAssertEqual(planner.plan(state: state, now: Date(timeIntervalSince1970: 910),
                                    deviceAvailable: true), .checkAt(Date(timeIntervalSince1970: 930)))
        XCTAssertEqual(planner.plan(state: state, now: Date(timeIntervalSince1970: 930),
                                    deviceAvailable: true), .checkNow)
    }

    func testPendingAttemptCannotBeScheduledUntilVerified() {
        var state = RenewalState(expiry: expiry)
        state.recordAttempt(at: Date(timeIntervalSince1970: 900))
        XCTAssertEqual(planner.plan(state: state, now: Date(timeIntervalSince1970: 999),
                                    deviceAvailable: true), .verificationRequired)
    }
}
