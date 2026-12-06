import Foundation

/// Whether the Mac should be held awake right now, from the switch position and the sessions.
/// Times are seconds on the monotonic clock.
public enum KeepAwakeDecision: Equatable {
    /// Nothing holds the Mac awake.
    case release
    /// Hold the Mac awake with no end in sight.
    case hold
    /// No session works; hold the Mac awake until this time, then let it sleep.
    case holdUntil(TimeInterval)
    /// No session worked for the whole grace period: end the hold, because the work is done.
    case releaseWorkDone

    /// - Parameters:
    ///   - isHolding: the Mac is held awake now.
    ///   - restartBlocked: a protection, the timer cap or an error ended the last hold while work
    ///     still ran. Automatic holds again only after no session worked for a moment.
    ///   - idleSince: when the controller saw the last working session stop while holding; nil
    ///     counts the grace period from `now`.
    public static func decide(
        position: MainSwitch,
        isHolding: Bool,
        isAnyWorking: Bool,
        restartBlocked: Bool,
        idleSince: TimeInterval?,
        now: TimeInterval,
        graceSeconds: TimeInterval
    ) -> KeepAwakeDecision {
        switch position {
        case .off:
            return .release
        case .on:
            return .hold
        case .automatic:
            if isAnyWorking {
                return restartBlocked ? .release : .hold
            }
            guard isHolding else { return .release }
            let end = (idleSince ?? now) + graceSeconds
            return now >= end ? .releaseWorkDone : .holdUntil(end)
        }
    }
}
