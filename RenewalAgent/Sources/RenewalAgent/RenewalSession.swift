import Foundation

public enum RenewalBootstrapResult: Equatable, Sendable {
    case initialized(VerifiedInstallation)
    case alreadyInitialized
    case verificationFailed
    case stateUnavailable
}

public enum RenewalLoopResult: Equatable, Sendable {
    case alreadyRunning
    case needsSetup
    case stopped
}

/// Owns the process lease, persistent store and single monitor for one installation.
/// The caller must put the database in an owner-protected directory and provide an actual
/// device verifier and renewal operation. A host must keep the process alive and start the loop.
/// No account or installation code is included.
public actor RenewalSession {
    private let lease: RenewalProcessLease
    private let store: SQLiteRenewalStateStore
    private let monitor: RenewalMonitor
    private let verifier: any RenewalVerifier
    private let clock: @Sendable () -> Date
    private var loopRunning = false

    public init(databaseURL: URL, operation: any RenewalOperation, verifier: any RenewalVerifier,
                policy: RenewalPolicy = RenewalPolicy(),
                clock: @escaping @Sendable () -> Date = { Date() }) throws {
        let lease = try RenewalProcessLease(lockFile: databaseURL.appendingPathExtension("lock"))
        let store = try SQLiteRenewalStateStore(databaseURL: databaseURL)
        self.lease = lease
        self.store = store
        self.verifier = verifier
        self.clock = clock
        self.monitor = RenewalMonitor(store: store, operation: operation, verifier: verifier,
                                      policy: policy, clock: clock)
    }

    /// Start from an independently checked device; never replace any existing saved state.
    public func bootstrap() async -> RenewalBootstrapResult {
        do {
            _ = try await store.load()
            return .alreadyInitialized
        } catch RenewalStoreError.stateMissing {
            // Only a missing record permits initialization; corruption and I/O errors stop here.
        } catch { return .stateUnavailable }
        let verified: VerifiedInstallation
        do { verified = try await verifier.verifyInstallation() }
        catch { return .verificationFailed }
        let expiry: Date?
        switch verified {
        case .absent: expiry = nil
        case .installed(let date): expiry = date
        }
        do {
            return try await store.initializeIfMissing(RenewalState(expiry: expiry)) ?
                .initialized(verified) : .alreadyInitialized
        } catch { return .stateUnavailable }
    }

    public func check(now: Date, deviceAvailable: Bool) async -> RenewalMonitorResult {
        await monitor.check(now: now, deviceAvailable: deviceAvailable)
    }

    /// Run while the host is alive. Cancel the calling task to stop waiting; an operation
    /// already started may finish, and its pending state is saved before it starts.
    /// Rechecking at least every 30 minutes also handles device and clock changes after sleep.
    public func run(
        deviceAvailable: @escaping @Sendable () async throws -> Bool,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
            try await Task.sleep(for: .seconds(seconds))
        }
    ) async -> RenewalLoopResult {
        guard !loopRunning else { return .alreadyRunning }
        loopRunning = true
        defer { loopRunning = false }
        while !Task.isCancelled {
            let available = (try? await deviceAvailable()) ?? false
            guard !Task.isCancelled else { break }
            let result = await monitor.check(now: clock(), deviceAvailable: available)
            if case .planned(.expiryRequired) = result { return .needsSetup }
            let delay = RenewalLoopTiming.delay(after: result, now: clock())
            do { try await sleep(delay) } catch { break }
        }
        return .stopped
    }
}

enum RenewalLoopTiming {
    static func delay(after result: RenewalMonitorResult, now: Date) -> TimeInterval {
        let next: RenewalSchedule?
        switch result {
        case .planned(let schedule): next = schedule
        case .attempted(_, let schedule), .recovered(_, let schedule): next = schedule
        case .alreadyRunning, .stateUnavailable: next = nil
        }
        let deadline: Date?
        switch next {
        case .checkAt(let date), .retryVerificationAt(let date): deadline = date
        case .waitForDevice(let date), .waitForVerificationDevice(let date): deadline = date
        case .checkNow, .verificationRequired: deadline = now
        case .expiryRequired, .none: deadline = nil
        }
        // Avoid a tight loop on immediate or stale deadlines; retry unavailable state later.
        return min(1_800, max(5, deadline.map { $0.timeIntervalSince(now) } ?? 1_800))
    }
}
