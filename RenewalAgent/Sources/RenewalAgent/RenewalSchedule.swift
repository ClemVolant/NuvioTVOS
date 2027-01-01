import Foundation

/// A scheduling instruction, not a timer or an installation operation.
public enum RenewalSchedule: Equatable, Sendable {
    case expiryRequired
    case verificationRequired
    case retryVerificationAt(Date)
    case waitForVerificationDevice(fallback: Date)
    case checkAt(Date)
    case waitForDevice(fallback: Date)
    case checkNow
}

public struct RenewalSchedulePlanner: Sendable {
    public let policy: RenewalPolicy
    public let deviceCheckInterval: TimeInterval

    public init(policy: RenewalPolicy = RenewalPolicy(),
                deviceCheckInterval: TimeInterval = 30 * 60) {
        precondition(deviceCheckInterval > 0 && deviceCheckInterval.isFinite)
        self.policy = policy
        self.deviceCheckInterval = deviceCheckInterval
    }

    /// Recalculate after wake, clock changes, state changes or a device notification.
    /// A device event never overrides the retry delay in `policy`.
    public func plan(state: RenewalState, now: Date, deviceAvailable: Bool) -> RenewalSchedule {
        switch state.decision(using: policy, now: now, deviceAvailable: deviceAvailable) {
        case .missingExpiry:
            return .expiryRequired
        case .verificationRequired:
            return deviceAvailable ? .verificationRequired :
                .waitForVerificationDevice(fallback: now.addingTimeInterval(deviceCheckInterval))
        case .waitUntil(let date):
            return .checkAt(date)
        case .retryWhenDeviceAvailable:
            return .waitForDevice(fallback: now.addingTimeInterval(deviceCheckInterval))
        case .ready:
            return .checkNow
        }
    }
}
