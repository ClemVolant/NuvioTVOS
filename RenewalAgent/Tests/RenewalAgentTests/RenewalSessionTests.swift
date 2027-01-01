import Foundation
import XCTest
@testable import RenewalAgent

private struct SessionVerifier: RenewalVerifier {
    let result: VerifiedInstallation
    func verifyInstallation() async throws -> VerifiedInstallation { result }
}

private struct SessionOperation: RenewalOperation {
    func renewAndVerify() async throws -> Date { throw Failure.unexpected }
    enum Failure: Error { case unexpected }
}

private actor SessionSleepProbe {
    enum Stop: Error { case expected }
    var delays: [TimeInterval] = []
    func wait(_ delay: TimeInterval) async throws {
        delays.append(delay)
        throw Stop.expected
    }
}

final class RenewalSessionTests: XCTestCase {
    func testRunningLoopSchedulesRecheckAndStopsOnSleepError() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date(timeIntervalSince1970: 1_000)
        let verifier = SessionVerifier(result: .installed(expiry: now.addingTimeInterval(400_000)))
        let session = try RenewalSession(databaseURL: dir.appendingPathComponent("state.sqlite"),
                                         operation: SessionOperation(), verifier: verifier,
                                         clock: { now })
        _ = await session.bootstrap()
        let probe = SessionSleepProbe()
        let result = await session.run(deviceAvailable: { true }, sleep: { try await probe.wait($0) })
        let delays = await probe.delays
        XCTAssertEqual(result, .stopped)
        XCTAssertEqual(delays, [1_800])
    }

    func testLoopTimingAvoidsImmediateRetryAndHonorsEarlierDeadlines() {
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(RenewalLoopTiming.delay(after: .planned(.checkNow), now: now), 5)
        XCTAssertEqual(RenewalLoopTiming.delay(after: .planned(.checkAt(now.addingTimeInterval(60))), now: now), 60)
        XCTAssertEqual(RenewalLoopTiming.delay(after: .stateUnavailable, now: now), 1_800)
    }

    func testBootstrapDoesNotOverwritePendingStateAndSecondSessionIsBlocked() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("state.sqlite")
        let now = Date(timeIntervalSince1970: 1_000)
        let verifier = SessionVerifier(result: .installed(expiry: now))
        let operation = SessionOperation()
        let session = try RenewalSession(databaseURL: url, operation: operation, verifier: verifier,
                                         clock: { now })
        let first = await session.bootstrap()
        XCTAssertEqual(first, .initialized(.installed(expiry: now)))
        XCTAssertThrowsError(try RenewalSession(databaseURL: url, operation: operation, verifier: verifier)) {
            XCTAssertEqual($0 as? RenewalLeaseError, .alreadyHeld)
        }
        // Simulate the recorded start of an interrupted attempt.
        let store = try SQLiteRenewalStateStore(databaseURL: url)
        var state = try await store.load()
        state.recordAttempt(at: now)
        try await store.save(state)
        let second = await session.bootstrap()
        let restored = try await store.load()
        XCTAssertEqual(second, .alreadyInitialized)
        XCTAssertTrue(restored.pendingVerification)
    }
}
