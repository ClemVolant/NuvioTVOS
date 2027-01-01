import Foundation
import XCTest
@testable import RenewalAgent

private enum TestError: Error { case expected }

private actor MemoryStore: RenewalStateStore {
    var state: RenewalState
    var failSave = false
    var failOnSave: Int?
    var saves = 0
    init(_ state: RenewalState, failSave: Bool = false, failOnSave: Int? = nil) {
        self.state = state
        self.failSave = failSave
        self.failOnSave = failOnSave
    }
    func load() async throws -> RenewalState { state }
    func save(_ state: RenewalState) async throws {
        saves += 1
        if failSave || failOnSave == saves { throw TestError.expected }
        self.state = state
    }
}

private actor TestOperation: RenewalOperation {
    let expiry: Date?
    var calls = 0
    init(expiry: Date?) { self.expiry = expiry }
    func renewAndVerify() async throws -> Date {
        calls += 1
        guard let expiry else { throw TestError.expected }
        return expiry
    }
}

private struct TestVerifier: RenewalVerifier {
    let result: VerifiedInstallation?
    func verifyInstallation() async throws -> VerifiedInstallation {
        guard let result else { throw TestError.expected }
        return result
    }
}

final class RenewalCoordinatorTests: XCTestCase {
    func testRecoveryDoesNotClearUncertainStateOnVerificationFailure() async throws {
        let now = Date(timeIntervalSince1970: 1_000)
        var pending = RenewalState(expiry: now)
        pending.recordAttempt(at: now)
        let store = MemoryStore(pending)
        let coordinator = RenewalCoordinator(store: store, operation: TestOperation(expiry: nil))
        let result = await coordinator.recover(using: TestVerifier(result: nil))
        let after = try await store.load()
        XCTAssertEqual(result, .verificationFailed)
        XCTAssertEqual(after, pending)
    }

    func testRecoveryRecordsVerifiedExpiryWithoutStartingAnotherOperation() async throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let expiry = now.addingTimeInterval(10_000)
        var pending = RenewalState(expiry: now)
        pending.recordAttempt(at: now)
        let store = MemoryStore(pending)
        let operation = TestOperation(expiry: nil)
        let coordinator = RenewalCoordinator(store: store, operation: operation)
        let result = await coordinator.recover(using: TestVerifier(result: .installed(expiry: expiry)))
        let after = try await store.load()
        let calls = await operation.calls
        XCTAssertEqual(result, .recovered(.installed(expiry: expiry)))
        XCTAssertEqual(after.expiry, expiry)
        XCTAssertFalse(after.pendingVerification)
        XCTAssertEqual(after.lastAttempt, now)
        XCTAssertEqual(calls, 0)
    }

    func testRecoveryDoesNotTreatFailedSaveAsSuccess() async throws {
        let now = Date(timeIntervalSince1970: 1_000)
        var pending = RenewalState(expiry: now)
        pending.recordAttempt(at: now)
        let store = MemoryStore(pending, failSave: true)
        let coordinator = RenewalCoordinator(store: store, operation: TestOperation(expiry: nil))
        let result = await coordinator.recover(using: TestVerifier(result: .absent))
        let after = try await store.load()
        XCTAssertEqual(result, .stateUnavailable)
        XCTAssertEqual(after, pending)
    }

    func testRecoveryWithoutPendingAttemptIsNoOp() async {
        let store = MemoryStore(RenewalState(expiry: nil))
        let coordinator = RenewalCoordinator(store: store, operation: TestOperation(expiry: nil))
        let result = await coordinator.recover(using: TestVerifier(result: .absent))
        XCTAssertEqual(result, .verificationNotRequired)
    }
    func testSaveFailurePreventsOperation() async {
        let now = Date(timeIntervalSince1970: 1_000)
        let store = MemoryStore(RenewalState(expiry: now), failSave: true)
        let operation = TestOperation(expiry: now.addingTimeInterval(100))
        let coordinator = RenewalCoordinator(store: store, operation: operation, clock: { now })
        let result = await coordinator.run(now: now, deviceAvailable: true)
        let calls = await operation.calls
        XCTAssertEqual(result, .stateUnavailable)
        XCTAssertEqual(calls, 0)
    }

    func testFailureKeepsAttemptForRetry() async throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let store = MemoryStore(RenewalState(expiry: now))
        let operation = TestOperation(expiry: nil)
        let coordinator = RenewalCoordinator(store: store, operation: operation, clock: { now })
        let result = await coordinator.run(now: now, deviceAvailable: true)
        let state = try await store.load()
        XCTAssertEqual(result, .operationFailed)
        XCTAssertEqual(state.lastAttempt, now)
        XCTAssertTrue(state.pendingVerification)
    }

    func testLostSuccessStateRequiresVerificationBeforeAnotherAttempt() async throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let store = MemoryStore(RenewalState(expiry: now), failOnSave: 2)
        let operation = TestOperation(expiry: now.addingTimeInterval(100))
        let coordinator = RenewalCoordinator(store: store, operation: operation, clock: { now })
        let first = await coordinator.run(now: now, deviceAvailable: true)
        let second = await coordinator.run(now: now.addingTimeInterval(100_000), deviceAvailable: true)
        let calls = await operation.calls
        XCTAssertEqual(first, .stateUnavailable)
        XCTAssertEqual(second, .deferred(.verificationRequired))
        XCTAssertEqual(calls, 1)
    }

    func testExpiredResultIsNotRecordedAsSuccess() async throws {
        let start = Date(timeIntervalSince1970: 1_000)
        let completion = start.addingTimeInterval(20)
        let store = MemoryStore(RenewalState(expiry: start))
        let operation = TestOperation(expiry: start.addingTimeInterval(10))
        let coordinator = RenewalCoordinator(store: store, operation: operation, clock: { completion })
        let result = await coordinator.run(now: start, deviceAvailable: true)
        let state = try await store.load()
        XCTAssertEqual(result, .invalidVerifiedExpiry)
        XCTAssertEqual(state.lastAttempt, start)
    }

    func testVerifiedSuccessClearsAttempt() async throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let expiry = now.addingTimeInterval(100)
        let store = MemoryStore(RenewalState(expiry: now))
        let operation = TestOperation(expiry: expiry)
        let coordinator = RenewalCoordinator(store: store, operation: operation, clock: { now })
        let result = await coordinator.run(now: now, deviceAvailable: true)
        let state = try await store.load()
        XCTAssertEqual(result, .renewed(expiry: expiry))
        XCTAssertEqual(state.expiry, expiry)
        XCTAssertNil(state.lastAttempt)
    }
}
