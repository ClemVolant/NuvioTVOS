import Foundation
import XCTest
@testable import RenewalAgent

private actor MonitorStore: RenewalStateStore {
    private var state: RenewalState
    init(_ state: RenewalState) { self.state = state }
    func load() async throws -> RenewalState { state }
    func save(_ state: RenewalState) async throws { self.state = state }
}

private actor MonitorOperation: RenewalOperation {
    var calls = 0
    let expiry: Date
    init(expiry: Date) { self.expiry = expiry }
    func renewAndVerify() async throws -> Date { calls += 1; return expiry }
}

private actor MonitorVerifier: RenewalVerifier {
    var calls = 0
    let expiry: Date
    init(expiry: Date) { self.expiry = expiry }
    func verifyInstallation() async throws -> VerifiedInstallation {
        calls += 1
        return .installed(expiry: expiry)
    }
}

private actor FailingMonitorVerifier: RenewalVerifier {
    enum Failure: Error { case unavailable }
    var calls = 0
    func verifyInstallation() async throws -> VerifiedInstallation {
        calls += 1
        throw Failure.unavailable
    }
}

final class RenewalMonitorTests: XCTestCase {
    func testFailedVerificationIsThrottledUntilRetryTime() async {
        let now = Date(timeIntervalSince1970: 1_000)
        var state = RenewalState(expiry: now)
        state.recordAttempt(at: now)
        let store = MonitorStore(state)
        let operation = MonitorOperation(expiry: now.addingTimeInterval(10_000))
        let verifier = FailingMonitorVerifier()
        let monitor = RenewalMonitor(store: store, operation: operation, verifier: verifier,
                                     clock: { now })
        let retry = now.addingTimeInterval(1_800)
        let first = await monitor.check(now: now, deviceAvailable: true)
        let second = await monitor.check(now: now.addingTimeInterval(1), deviceAvailable: true)
        let beforeRetry = await verifier.calls
        XCTAssertEqual(first, .recovered(.verificationFailed, next: .retryVerificationAt(retry)))
        XCTAssertEqual(second, .planned(.retryVerificationAt(retry)))
        XCTAssertEqual(beforeRetry, 1)
        _ = await monitor.check(now: retry, deviceAvailable: true)
        let afterRetry = await verifier.calls
        let operationCalls = await operation.calls
        XCTAssertEqual(afterRetry, 2)
        XCTAssertEqual(operationCalls, 0)
    }
    func testDueRenewalRunsOnceAndPlansFromSavedExpiry() async {
        let now = Date(timeIntervalSince1970: 1_000)
        let expiry = now.addingTimeInterval(400_000)
        let store = MonitorStore(RenewalState(expiry: now))
        let operation = MonitorOperation(expiry: expiry)
        let verifier = MonitorVerifier(expiry: expiry)
        let monitor = RenewalMonitor(store: store, operation: operation, verifier: verifier, clock: { now })
        let result = await monitor.check(now: now, deviceAvailable: true)
        XCTAssertEqual(result, .attempted(.renewed(expiry: expiry),
                                           next: .checkAt(expiry.addingTimeInterval(-172_800))))
        let calls = await operation.calls
        XCTAssertEqual(calls, 1)
    }

    func testPendingRecoveryDoesNotStartAnotherRenewal() async {
        let now = Date(timeIntervalSince1970: 1_000)
        var state = RenewalState(expiry: now)
        state.recordAttempt(at: now)
        let store = MonitorStore(state)
        let operation = MonitorOperation(expiry: now.addingTimeInterval(100))
        let verifier = MonitorVerifier(expiry: now)
        let monitor = RenewalMonitor(store: store, operation: operation, verifier: verifier, clock: { now })
        let result = await monitor.check(now: now, deviceAvailable: true)
        XCTAssertEqual(result, .recovered(.recovered(.installed(expiry: now)),
                                          next: .checkAt(now.addingTimeInterval(21_600))))
        let calls = await operation.calls
        XCTAssertEqual(calls, 0)
    }

    func testUnavailableDeviceDoesNotStartRecovery() async {
        let now = Date(timeIntervalSince1970: 1_000)
        var state = RenewalState(expiry: now)
        state.recordAttempt(at: now)
        let store = MonitorStore(state)
        let operation = MonitorOperation(expiry: now)
        let verifier = MonitorVerifier(expiry: now)
        let monitor = RenewalMonitor(store: store, operation: operation, verifier: verifier)
        let result = await monitor.check(now: now, deviceAvailable: false)
        let calls = await verifier.calls
        XCTAssertEqual(result, .planned(.waitForVerificationDevice(fallback: now.addingTimeInterval(1_800))))
        XCTAssertEqual(calls, 0)
    }
}
