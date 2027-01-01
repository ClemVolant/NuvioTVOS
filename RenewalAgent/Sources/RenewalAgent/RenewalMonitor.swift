import Foundation

/// A single event-driven check; a host must arrange wakeups and device notifications.
public enum RenewalMonitorResult: Equatable, Sendable {
    case alreadyRunning
    case stateUnavailable
    case planned(RenewalSchedule)
    case attempted(RenewalRunResult, next: RenewalSchedule?)
    case recovered(RenewalRecoveryResult, next: RenewalSchedule?)
}

/// Own one monitor and coordinator per installation. This does not provide a
/// cross-process lock, a timer, persistence, signing, or an installation operation.
public actor RenewalMonitor {
    private let store: any RenewalStateStore
    private let coordinator: RenewalCoordinator
    private let verifier: any RenewalVerifier
    private let planner: RenewalSchedulePlanner
    private let clock: @Sendable () -> Date
    private var running = false
    // In-memory throttle only; durable retry timing remains a future responsibility.
    private var verificationRetryNotBefore: Date?

    public init(store: any RenewalStateStore, operation: any RenewalOperation,
                verifier: any RenewalVerifier, policy: RenewalPolicy = RenewalPolicy(),
                clock: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.coordinator = RenewalCoordinator(store: store, operation: operation, policy: policy, clock: clock)
        self.verifier = verifier
        self.planner = RenewalSchedulePlanner(policy: policy)
        self.clock = clock
    }

    /// Performs at most one recovery or renewal, then recalculates from saved state.
    /// Recovery never immediately starts another renewal in the same check.
    public func check(now: Date, deviceAvailable: Bool) async -> RenewalMonitorResult {
        guard !running else { return .alreadyRunning }
        running = true
        defer { running = false }
        let state: RenewalState
        do { state = try await store.load() } catch { return .stateUnavailable }
        if state.pendingVerification, let retry = verificationRetryNotBefore, now < retry {
            return .planned(.retryVerificationAt(retry))
        }
        let schedule = planner.plan(state: state, now: now, deviceAvailable: deviceAvailable)
        switch schedule {
        case .verificationRequired:
            // Avoid querying a device known to be unavailable.
            guard deviceAvailable else { return .planned(schedule) }
            let result = await coordinator.recover(using: verifier)
            if result == .verificationFailed || result == .stateUnavailable {
                let retry = clock().addingTimeInterval(planner.deviceCheckInterval)
                verificationRetryNotBefore = retry
                return .recovered(result, next: .retryVerificationAt(retry))
            }
            verificationRetryNotBefore = nil
            return .recovered(result, next: await nextSchedule(now: now, deviceAvailable: deviceAvailable))
        case .checkNow:
            let result = await coordinator.run(now: now, deviceAvailable: deviceAvailable)
            return .attempted(result, next: await nextSchedule(now: now, deviceAvailable: deviceAvailable))
        default:
            return .planned(schedule)
        }
    }

    private func nextSchedule(now: Date, deviceAvailable: Bool) async -> RenewalSchedule? {
        guard let state = try? await store.load() else { return nil }
        return planner.plan(state: state, now: now, deviceAvailable: deviceAvailable)
    }
}
