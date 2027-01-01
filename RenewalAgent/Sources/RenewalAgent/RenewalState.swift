import Foundation

/// State for one installation. Persistence and device operations are separate concerns.
public struct RenewalState: Equatable, Sendable {
    public private(set) var expiry: Date?
    public private(set) var lastAttempt: Date?

    public init(expiry: Date?, lastAttempt: Date? = nil) {
        self.expiry = expiry
        self.lastAttempt = lastAttempt
    }

    /// Record the start of an attempt so failures remain subject to the retry delay.
    public mutating func recordAttempt(at date: Date) {
        lastAttempt = date
    }

    /// Only accept a verified, future expiry after an attempted installation.
    /// An invalid result leaves the previous state intact.
    @discardableResult
    public mutating func recordSuccess(verifiedExpiry: Date, at date: Date) -> Bool {
        guard let lastAttempt, lastAttempt <= date, verifiedExpiry > date else { return false }
        expiry = verifiedExpiry
        self.lastAttempt = nil
        return true
    }

    public func decision(using policy: RenewalPolicy, now: Date,
                         deviceAvailable: Bool) -> RenewalDecision {
        policy.evaluate(now: now, expiry: expiry, lastAttempt: lastAttempt,
                        deviceAvailable: deviceAvailable)
    }
}
