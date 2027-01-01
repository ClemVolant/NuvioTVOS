import Foundation
import XCTest
@testable import RenewalAgent

private actor InterruptedOperation: RenewalOperation {
    enum Failure: Error { case interrupted }
    let store: SQLiteRenewalStateStore
    var sawPending = false
    init(store: SQLiteRenewalStateStore) { self.store = store }
    func renewAndVerify() async throws -> Date {
        sawPending = try await store.load().pendingVerification
        throw Failure.interrupted
    }
}

final class SQLiteRenewalStateStoreTests: XCTestCase {
    func testCoordinatorPersistsPendingBeforeAnInterruptedOperation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("state.sqlite")
        let store = try SQLiteRenewalStateStore(databaseURL: url)
        let now = Date(timeIntervalSince1970: 1_000)
        try await store.save(RenewalState(expiry: now))
        let operation = InterruptedOperation(store: store)
        let coordinator = RenewalCoordinator(store: store, operation: operation, clock: { now })
        let result = await coordinator.run(now: now, deviceAvailable: true)
        let sawPending = await operation.sawPending
        let reopened = try SQLiteRenewalStateStore(databaseURL: url)
        let restored = try await reopened.load()
        XCTAssertEqual(result, .operationFailed)
        XCTAssertTrue(sawPending)
        XCTAssertTrue(restored.pendingVerification)
        XCTAssertEqual(restored.decision(using: RenewalPolicy(), now: now, deviceAvailable: true),
                       .verificationRequired)
    }

    func testMissingStateFailsAndPendingAttemptSurvivesReopening() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("state.sqlite")
        let first = try SQLiteRenewalStateStore(databaseURL: url)
        do {
            _ = try await first.load()
            XCTFail("A missing state must not be treated as a fresh installation")
        } catch { XCTAssertEqual(error as? RenewalStoreError, .stateMissing) }
        let now = Date(timeIntervalSince1970: 1_000)
        var state = RenewalState(expiry: now)
        state.recordAttempt(at: now)
        try await first.save(state)
        let reopened = try SQLiteRenewalStateStore(databaseURL: url)
        let restored = try await reopened.load()
        XCTAssertEqual(restored, state)
        XCTAssertEqual(restored.decision(using: RenewalPolicy(), now: now, deviceAvailable: true),
                       .verificationRequired)
    }

    func testInvalidPendingStateCannotBeSaved() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try SQLiteRenewalStateStore(databaseURL: directory.appendingPathComponent("state.sqlite"))
        do {
            try await store.save(RenewalState(expiry: nil, pendingVerification: true))
            XCTFail("Invalid state must be rejected")
        } catch { XCTAssertEqual(error as? RenewalStoreError, .invalidState) }
    }
}
