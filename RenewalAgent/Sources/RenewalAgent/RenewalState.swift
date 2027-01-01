import Foundation

/// State for one installation. Persistence and device operations are separate concerns.
public struct RenewalState: Equatable, Sendable {
    public private(set) var expiry: Date?
    public private(set) var lastAttempt: Date?
    public private(set) var pendingVerification: Bool

    public init(expiry: Date?, lastAttempt: Date? = nil, pendingVerification: Bool = false) {
        self.expiry = expiry
        self.lastAttempt = lastAttempt
        self.pendingVerification = pendingVerification
    }

    /// Record the start of an attempt so failures remain subject to the retry delay.
    public mutating func recordAttempt(at date: Date) {
        lastAttempt = date
        pendingVerification = true
    }

    /// Only accept a verified, future expiry after an attempted installation.
    /// An invalid result leaves the previous state intact.
    @discardableResult
    public mutating func recordSuccess(verifiedExpiry: Date, at date: Date) -> Bool {
        guard pendingVerification, let lastAttempt, lastAttempt <= date, verifiedExpiry > date else { return false }
        expiry = verifiedExpiry
        self.lastAttempt = nil
        pendingVerification = false
        return true
    }

    /// Resolve an interrupted or ambiguous attempt after independently checking the device.
    /// A nil expiry represents a verified absence; the caller must never use it for an error.
    /// Preserve the attempt date so an unsuccessful renewal remains rate-limited.
    @discardableResult
    public mutating func recordVerifiedCurrentExpiry(_ verifiedExpiry: Date?) -> Bool {
        guard pendingVerification else { return false }
        expiry = verifiedExpiry
        pendingVerification = false
        return true
    }

    public func decision(using policy: RenewalPolicy, now: Date,
                         deviceAvailable: Bool) -> RenewalDecision {
        if pendingVerification { return .verificationRequired }
        return policy.evaluate(now: now, expiry: expiry, lastAttempt: lastAttempt,
                        deviceAvailable: deviceAvailable)
    }
}
