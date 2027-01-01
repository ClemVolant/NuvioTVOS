import Foundation

/// A decision only. This type does not schedule, sign, install, or access an account.
public enum RenewalDecision: Equatable, Sendable {
    case missingExpiry
    case verificationRequired
    case waitUntil(Date)
    case retryWhenDeviceAvailable
    case ready
}

public struct RenewalPolicy: Sendable {
    public let leadTime: TimeInterval
    public let retryInterval: TimeInterval

    /// Defaults leave time for retries before a short-lived profile expires.
    public init(leadTime: TimeInterval = 2 * 24 * 60 * 60,
                retryInterval: TimeInterval = 6 * 60 * 60) {
        precondition(leadTime >= 0 && leadTime.isFinite)
        precondition(retryInterval > 0 && retryInterval.isFinite)
        self.leadTime = leadTime
        self.retryInterval = retryInterval
    }

    /// `lastAttempt` belongs to this installation and must be cleared after a successful renewal.
    public func evaluate(now: Date, expiry: Date?, lastAttempt: Date?,
                         deviceAvailable: Bool) -> RenewalDecision {
        guard let expiry else { return .missingExpiry }
        let due = expiry.addingTimeInterval(-leadTime)
        guard now >= due else { return .waitUntil(due) }
        if let lastAttempt {
            let nextAttempt = lastAttempt.addingTimeInterval(retryInterval)
            if now < nextAttempt { return .waitUntil(nextAttempt) }
        }
        guard deviceAvailable else { return .retryWhenDeviceAvailable }
        return .ready
    }
}
