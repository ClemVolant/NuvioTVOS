import Foundation

/// A versioned representation for a future durable store. This type performs no I/O.
/// A store must still use crash-safe persistence and enforce a single coordinator.
public enum RenewalSnapshotError: Error, Equatable {
    case unsupportedVersion
    case inconsistentState
}

public struct RenewalStateSnapshot: Codable, Sendable {
    private let version: Int
    private let expiry: Date?
    private let lastAttempt: Date?
    private let pendingVerification: Bool

    public init(state: RenewalState) {
        version = 1
        expiry = state.expiry
        lastAttempt = state.lastAttempt
        pendingVerification = state.pendingVerification
    }

    /// Invalid or future records must not be interpreted as a fresh installation.
    public func restore() throws -> RenewalState {
        guard version == 1 else { throw RenewalSnapshotError.unsupportedVersion }
        guard (!pendingVerification || lastAttempt != nil),
              expiry.map({ $0.timeIntervalSinceReferenceDate.isFinite }) ?? true,
              lastAttempt.map({ $0.timeIntervalSinceReferenceDate.isFinite }) ?? true
        else { throw RenewalSnapshotError.inconsistentState }
        return RenewalState(expiry: expiry, lastAttempt: lastAttempt,
                            pendingVerification: pendingVerification)
    }
}
