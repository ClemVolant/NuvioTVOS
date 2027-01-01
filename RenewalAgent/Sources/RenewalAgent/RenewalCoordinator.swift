import Foundation

/// An implementation must durably save the state or throw before returning.
public protocol RenewalStateStore: Sendable {
    func load() async throws -> RenewalState
    func save(_ state: RenewalState) async throws
}

/// Implementations must verify the installed profile and return its actual expiry.
/// No signing, account access, installation, or device implementation is supplied here.
public protocol RenewalOperation: Sendable {
    func renewAndVerify() async throws -> Date
}

/// A verifier must distinguish a confirmed absence from an unavailable device or error.
public enum VerifiedInstallation: Equatable, Sendable {
    case absent
    case installed(expiry: Date)
}

public protocol RenewalVerifier: Sendable {
    func verifyInstallation() async throws -> VerifiedInstallation
}

public enum RenewalRecoveryResult: Equatable, Sendable {
    case alreadyRunning
    case verificationNotRequired
    case verificationFailed
    case stateUnavailable
    case recovered(VerifiedInstallation)
}

public enum RenewalRunResult: Equatable, Sendable {
    case alreadyRunning
    case deferred(RenewalDecision)
    case renewed(expiry: Date)
    case invalidVerifiedExpiry
    case stateUnavailable
    case operationFailed
}

/// Coordinates one installation in-process. The caller supplies the clock and device status.
public actor RenewalCoordinator {
    private let store: any RenewalStateStore
    private let operation: any RenewalOperation
    private let policy: RenewalPolicy
    private let clock: @Sendable () -> Date
    private var running = false

    public init(store: any RenewalStateStore, operation: any RenewalOperation,
                policy: RenewalPolicy = RenewalPolicy(),
                clock: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.operation = operation
        self.policy = policy
        self.clock = clock
    }

    public func run(now: Date, deviceAvailable: Bool) async -> RenewalRunResult {
        guard !running else { return .alreadyRunning }
        running = true
        defer { running = false }

        var state: RenewalState
        do { state = try await store.load() } catch { return .stateUnavailable }
        let decision = state.decision(using: policy, now: now, deviceAvailable: deviceAvailable)
        guard decision == .ready else { return .deferred(decision) }
        state.recordAttempt(at: now)
        do { try await store.save(state) } catch { return .stateUnavailable }
        let expiry: Date
        do { expiry = try await operation.renewAndVerify() } catch { return .operationFailed }
        guard state.recordSuccess(verifiedExpiry: expiry, at: clock()) else { return .invalidVerifiedExpiry }
        do { try await store.save(state) } catch { return .stateUnavailable }
        return .renewed(expiry: expiry)
    }

    /// Resolve uncertain state without rebuilding or installing anything. Errors leave the
    /// pending marker in place, preventing a second attempt until verification succeeds.
    public func recover(using verifier: any RenewalVerifier) async -> RenewalRecoveryResult {
        guard !running else { return .alreadyRunning }
        running = true
        defer { running = false }
        var state: RenewalState
        do { state = try await store.load() } catch { return .stateUnavailable }
        guard state.pendingVerification else { return .verificationNotRequired }
        let verified: VerifiedInstallation
        do { verified = try await verifier.verifyInstallation() } catch { return .verificationFailed }
        switch verified {
        case .absent:
            guard state.recordVerifiedCurrentExpiry(nil) else { return .stateUnavailable }
        case .installed(let expiry):
            guard state.recordVerifiedCurrentExpiry(expiry) else { return .stateUnavailable }
        }
        do { try await store.save(state) } catch { return .stateUnavailable }
        return .recovered(verified)
    }
}
