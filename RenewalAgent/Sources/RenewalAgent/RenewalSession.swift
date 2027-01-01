import Foundation

public enum RenewalBootstrapResult: Equatable, Sendable {
    case initialized(VerifiedInstallation)
    case alreadyInitialized
    case verificationFailed
    case stateUnavailable
}

/// Owns the process lease, persistent store and single monitor for one installation.
/// The caller must put the database in an owner-protected directory and provide an actual
/// device verifier and renewal operation. No timer, account or installation code is included.
public actor RenewalSession {
    private let lease: RenewalProcessLease
    private let store: SQLiteRenewalStateStore
    private let monitor: RenewalMonitor
    private let verifier: any RenewalVerifier

    public init(databaseURL: URL, operation: any RenewalOperation, verifier: any RenewalVerifier,
                policy: RenewalPolicy = RenewalPolicy(),
                clock: @escaping @Sendable () -> Date = { Date() }) throws {
        let lease = try RenewalProcessLease(lockFile: databaseURL.appendingPathExtension("lock"))
        let store = try SQLiteRenewalStateStore(databaseURL: databaseURL)
        self.lease = lease
        self.store = store
        self.verifier = verifier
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
}
