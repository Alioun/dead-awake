import Combine
import Foundation
import LidAwakeShared

/// Why and when the Mac stopped being held awake, for the alerts and the run report.
public struct RunStop: Equatable {
    /// The switch position the hold ran under.
    public let mode: MainSwitch
    public let reason: ModeOffReason
    public let time: Date

    public init(mode: MainSwitch, reason: ModeOffReason, time: Date) {
        self.mode = mode
        self.reason = reason
        self.time = time
    }

    /// A stop the user did not ask for and the work did not cause: a protection, the timer cap or
    /// an error. Automatic does not hold the Mac again after one until no session works.
    public var blocksRestart: Bool {
        switch reason {
        case .user, .workDone, .previousSession: return false
        // Sleep now overrides the running work, so Automatic waits until no session works.
        case .stopped, .batteryHot, .error, .sleepNow: return true
        }
    }
}

/// The battery reached its temperature limit before a hold could start.
public struct BatteryTooHot: LocalizedError, Equatable {
    public let celsius: Int

    public var errorDescription: String? {
        RunStopNotice.batteryHot(celsius: celsius)
    }
}

/// Runs the main switch: decides from the sessions whether the Mac is held awake, starts and ends
/// the helper's session for it and records why each hold ends.
@MainActor
public final class ModeController: ObservableObject, ScheduledModeStarting {
    @Published public private(set) var mode: MainSwitch = .off {
        didSet { settleShownMode() }
    }
    @Published public private(set) var message: ModeMessage?
    @Published public private(set) var isBusy = false {
        didSet { settleShownMode() }
    }
    /// The position the window shows. It changes only once a switch is over.
    @Published public private(set) var shownMode: MainSwitch = .off
    /// True while the helper holds the Mac awake.
    @Published public private(set) var isHolding = false
    /// Monotonic time the current hold started; the timer cap counts from here.
    @Published public private(set) var holdStartedAt: TimeInterval?
    /// Monotonic time the grace period after the work ends runs out; nil outside it.
    @Published public private(set) var graceEndsAt: TimeInterval?
    /// True while the helper holds the session paused on battery power.
    @Published public private(set) var isPaused = false
    /// The last time a hold ended, with the reason.
    @Published public private(set) var lastStop: RunStop?

    public let preferences: SafetyPreferences
    public let registry: SessionRegistry

    private let displayAssertion: PowerAssertion
    private let helper: HelperPreparing
    private let sessions: LidSessionService
    private let activity: ActivityHolding
    private let powerSourceMonitor: PowerSourceMonitoring
    private let powerSource: PowerSourceReading
    private let batteryTemperature: BatteryTemperatureReading
    private let notifier: StopNotifying
    private let lidMonitor: LidMonitoring
    private let screenLocker: ScreenLocking
    private let externalDisplays: ExternalDisplayReading
    private let displaySleeper: DisplaySleeping
    private let systemSleeper: SystemSleeping
    private let activityLog: ActivityLogging
    private let idleEvents: IdleEventFetching
    private let leaseSeconds: Int
    private let renewalSleep: () async throws -> Void
    private let timerCheckSleep: () async throws -> Void
    private let now: () -> TimeInterval
    private let wallClock: () -> Date
    private var renewalTask: Task<Void, Never>?
    private var checkTask: Task<Void, Never>?
    private var subscriptions: Set<AnyCancellable> = []
    private var requestedAuthorization = false
    /// The position the current hold runs under, for the log.
    private var holdMode: MainSwitch = .automatic
    /// When the controller saw the last working session stop during a hold.
    private var idleSince: TimeInterval?
    /// A protection, the timer cap or an error ended the last hold; cleared once no session works.
    private var restartBlocked = false
    /// Wake at held the Mac from Off; the switch goes back to Off when that hold ends.
    private var returnsToOffAfterHold = false
    /// When the current hold started on the wall clock, so a stop the helper recorded earlier is not
    /// reported as its end.
    /// When the current hold began, on the wall clock.
    public private(set) var holdStartedWall: Date?
    /// Keep awake on an alert holds the Mac until this monotonic time; nil when it was not chosen.
    private var keepAwakeUntil: TimeInterval?
    /// A session worked during the current hold since the last grace period began, so the end of
    /// that work is announced once and a hold started without work is not.
    private var workedDuringHold = false

    public init(
        displayAssertion: PowerAssertion = DisplaySleepAssertion(),
        helper: HelperPreparing,
        sessions: LidSessionService,
        preferences: SafetyPreferences,
        registry: SessionRegistry? = nil,
        notifier: StopNotifying,
        activity: ActivityHolding = AppNapActivity(),
        powerSourceMonitor: PowerSourceMonitoring = IOKitPowerSourceMonitor(),
        powerSource: PowerSourceReading = IOKitPowerSource(),
        batteryTemperature: BatteryTemperatureReading = IOKitBatteryTemperature(),
        lidMonitor: LidMonitoring = IOKitLidMonitor(),
        screenLocker: ScreenLocking = LoginScreenLocker(),
        externalDisplays: ExternalDisplayReading = CGExternalDisplays(),
        displaySleeper: DisplaySleeping = PmsetDisplaySleep(),
        systemSleeper: SystemSleeping = PmsetSystemSleep(),
        activityLog: ActivityLogging = NoActivityLog(),
        idleEvents: IdleEventFetching = NoIdleEvents(),
        leaseSeconds: Int = 120,
        renewalSleep: @escaping () async throws -> Void = { try await Task.sleep(nanoseconds: 30_000_000_000) },
        timerCheckSleep: @escaping () async throws -> Void = { try await Task.sleep(nanoseconds: 5_000_000_000) },
        now: @escaping () -> TimeInterval = { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000 },
        wallClock: @escaping () -> Date = Date.init
    ) {
        self.displayAssertion = displayAssertion
        self.helper = helper
        self.sessions = sessions
        self.preferences = preferences
        self.registry = registry ?? SessionRegistry()
        self.notifier = notifier
        self.activity = activity
        self.powerSourceMonitor = powerSourceMonitor
        self.powerSource = powerSource
        self.batteryTemperature = batteryTemperature
        self.lidMonitor = lidMonitor
        self.screenLocker = screenLocker
        self.externalDisplays = externalDisplays
        self.displaySleeper = displaySleeper
        self.systemSleeper = systemSleeper
        self.activityLog = activityLog
        self.idleEvents = idleEvents
        self.leaseSeconds = leaseSeconds
        self.renewalSleep = renewalSleep
        self.timerCheckSleep = timerCheckSleep
        self.now = now
        self.wallClock = wallClock
        preferences.changes.sink { [weak self] in
            Task { @MainActor in await self?.safetyChanged() }
        }.store(in: &subscriptions)
        preferences.$keepScreenOnEnabled.dropFirst().sink { [weak self] isOn in
            MainActor.assumeIsolated { self?.updateScreenAssertion(enabled: isOn) }
        }.store(in: &subscriptions)
        // @Published sends before the change; the task runs after it. Changes made in one go reach
        // `reconcile` together, so each moment is noted here: work restarts the grace period, and a
        // moment without work clears the restart block.
        self.registry.$sessions.dropFirst().sink { [weak self] sessions in
            MainActor.assumeIsolated {
                guard let self else { return }
                if sessions.contains(where: \.isWorking) {
                    self.idleSince = nil
                } else {
                    self.restartBlocked = false
                }
            }
            Task { @MainActor in await self?.reconcile() }
        }.store(in: &subscriptions)
        powerSourceMonitor.start { [weak self] in
            Task { @MainActor in await self?.powerSourceChanged() }
        }
        lidMonitor.start { [weak self] closed in
            MainActor.assumeIsolated { self?.lidChanged(closed: closed) }
        }
    }

    /// Shown under the lock setting when it is on but this macOS cannot lock the screen.
    public var screenLockNotice: String? {
        preferences.lockOnLidCloseEnabled && !screenLocker.isAvailable ? ScreenLockNotice.unavailable : nil
    }

    /// Seconds left on the timer cap of the current hold; nil when the timer is off or nothing holds.
    public func timerRemaining() -> TimeInterval? {
        guard let holdStartedAt, let limit = preferences.timerLimit else { return nil }
        return max(0, TimeInterval(limit) - (now() - holdStartedAt))
    }

    /// Seconds until the Mac may sleep after the work ended; nil outside the grace period.
    public func sleepsIn() -> TimeInterval? {
        graceEndsAt.map { max(0, $0 - now()) }
    }

    private func settleShownMode() {
        if !isBusy, shownMode != mode {
            shownMode = mode
        }
    }

    /// The user's choice of a switch position, stored for the next launch.
    public func select(_ newMode: MainSwitch) async throws {
        guard newMode != mode, !isBusy else { return }
        try await busy {
            message = nil
            returnsToOffAfterHold = false
            restartBlocked = false
            switch newMode {
            case .off:
                if isHolding {
                    await endHold(reason: .user)
                }
                mode = .off
                stopChecks()
            case .automatic:
                requestNotificationAuthorization()
                if isHolding {
                    holdMode = .automatic
                }
                mode = .automatic
                startChecks()
            case .on:
                requestNotificationAuthorization()
                if isHolding {
                    holdMode = .on
                } else {
                    do {
                        try await startHold(as: .on, bySchedule: false)
                    } catch {
                        message = .couldNotTurnOn(RefusalNotice.text(for: error))
                        throw error
                    }
                }
                idleSince = nil
                graceEndsAt = nil
                mode = .on
                startChecks()
            }
            preferences.mainSwitch = newMode
        }
        await reconcile()
    }

    /// Ends the hold for quitting the app, leaving the stored position as it is.
    public func endForQuit() async {
        guard isHolding else { return }
        await busy {
            await endHold(reason: .user)
        }
    }

    /// Called after the Mac woke on schedule. In Off or in Automatic with nothing held, holds the Mac
    /// awake for the grace period, so work the wake was for can start; in Off the switch returns to
    /// Off once that hold ends.
    public func turnOnBySchedule() async {
        guard !isBusy, !isHolding, mode != .on else { return }
        // After a protection, timer or error stop, Automatic waits until no session works.
        guard !(mode == .automatic && restartBlocked) else { return }
        guard powerSource.read().source == .ac else {
            activityLog.record(.modeSkipped(.automatic, .notOnPower))
            return
        }
        let wasOff = mode == .off
        await busy {
            do {
                try await startHold(as: .automatic, bySchedule: true)
            } catch {
                activityLog.record(.modeSkipped(.automatic, .error(error.localizedDescription)))
                return
            }
            idleSince = now()
            if wasOff {
                returnsToOffAfterHold = true
                mode = .automatic
                startChecks()
            }
        }
        await reconcile()
    }

    /// Removes the current message; choosing a position does this so an old reason does not stay.
    /// Keep awake on an alert: holds the Mac for `minutes` from now, even when no work runs. The
    /// timer cap and the protections still end the hold. Returns false, changing nothing, while the
    /// switch is Off or after a protection, the timer cap or an error ended a hold while work runs,
    /// and false when the hold could not start.
    @discardableResult
    public func keepAwake(minutes: Int) async -> Bool {
        guard mode != .off, !restartBlocked else { return false }
        keepAwakeUntil = now() + TimeInterval(minutes * 60)
        await reconcile()
        return isHolding
    }

    /// Sleep now on an alert: ends the hold and puts the Mac to sleep. Like a protection, it keeps
    /// Automatic from holding again until no session works, and On falls back to Automatic.
    public func sleepNow() async {
        guard !isBusy else { return }
        if isHolding {
            await busy {
                await endHold(reason: .sleepNow)
            }
        }
        systemSleeper.sleepNow()
    }

    public func dismissMessage() {
        message = nil
    }

    /// Ends a session or clears a lid-closed flag left over from an earlier run and reports why the helper
    /// last stopped, if the helper is ready.
    public func clearLeftover() async {
        guard await helper.isReady(), !isHolding, !isBusy else { return }
        await busy {
            var endedSession = false
            do {
                // A session the helper still holds belongs to an earlier run of the app; its lease would keep
                // the Mac awake for up to two minutes. Without a status the flag is cleared as before.
                if let status = try? await sessions.sessionStatus(), status.session != .noSession {
                    try await sessions.endSession()
                    endedSession = true
                } else {
                    try await sessions.clearLeftover()
                }
            } catch {
                message = .failed(error.localizedDescription)
            }
            await recordIdleEvents()
            if let record = await takeStopReason() {
                report(record, mode: holdMode)
                return
            }
            if endedSession {
                message = .restarted
                noteStop(RunStop(mode: holdMode, reason: .previousSession, time: wallClock()))
            }
        }
    }

    // MARK: - Deciding

    /// Holds the Mac awake or lets it sleep, as `KeepAwakeDecision` says for this moment.
    func reconcile() async {
        guard !isBusy, mode != .off else { return }
        let working = registry.isAnyWorking
        if working {
            idleSince = nil
        } else {
            restartBlocked = false
            if isHolding, idleSince == nil {
                idleSince = now()
            }
        }
        let decision = KeepAwakeDecision.decide(
            position: mode,
            isHolding: isHolding,
            isAnyWorking: working,
            restartBlocked: restartBlocked,
            idleSince: idleSince,
            now: now(),
            graceSeconds: preferences.workEndGraceSeconds,
            keepAwakeUntil: keepAwakeUntil
        )
        switch decision {
        case .release:
            graceEndsAt = nil
        case .hold:
            graceEndsAt = nil
            if isHolding {
                workedDuringHold = workedDuringHold || working
                return
            }
            await busy {
                do {
                    try await startHold(as: mode, bySchedule: false)
                    workedDuringHold = working
                } catch {
                    // Tried again once no session works, so a refusal is not repeated every few seconds.
                    message = .couldNotTurnOn(RefusalNotice.text(for: error))
                    restartBlocked = true
                    // A refused Keep awake is dropped too; otherwise it asks again on every check.
                    keepAwakeUntil = nil
                }
            }
        case .holdUntil(let end):
            let begins = graceEndsAt == nil
            graceEndsAt = end
            if begins, workedDuringHold {
                workedDuringHold = false
                notifier.workEnded(sleepsIn: max(0, end - now()))
            }
        case .releaseWorkDone:
            await busy {
                await endHold(reason: .workDone(minutes: preferences.workEndGraceMinutes))
            }
        }
    }

    /// The check every few seconds while the switch is not Off.
    func check() async {
        await checkBatteryTemperature()
        await checkTimer()
        await reconcile()
    }

    func renew() async {
        guard isHolding, !isBusy else { return }
        do {
            try await sessions.renewSession(leaseSeconds: leaseSeconds, safety: preferences.helperSettings)
            await recordIdleEvents()
            await updatePauseState()
        } catch {
            // The user may have ended the hold while the renewal was in flight.
            guard isHolding, !isBusy else { return }
            await busy {
                // Ending the session clears what the helper left behind, even when it already ended it.
                // A stop the helper made before the call failed is the reason the hold ended.
                let since = holdStartedWall
                let mode = await stopHolding()
                if let record = await takeStopReason(since: since) {
                    report(record, mode: mode)
                    holdEnded(blocksRestart: true)
                    return
                }
                message = .turnedOffWithError(error.localizedDescription)
                noteStop(RunStop(mode: mode, reason: .error(error.localizedDescription), time: wallClock()))
                holdEnded(blocksRestart: true)
            }
        }
    }

    func checkTimer() async {
        guard isHolding, !isBusy, let remaining = timerRemaining(), remaining <= 0 else { return }
        // The helper ends the session on its own; renewing finds out sooner.
        await renew()
    }

    func checkBatteryTemperature() async {
        guard isHolding, !isBusy, let celsius = batteryTooHot() else { return }
        await busy {
            guard await endHold(reason: .batteryHot(celsius: celsius)) else { return }
            let body = RunStopNotice.batteryHot(celsius: celsius)
            notifier.postStop(title: StopNotice.title, body: body)
            message = .turnedOff(body)
        }
    }

    /// The battery temperature in whole degrees when it is at or above the limit.
    private func batteryTooHot() -> Int? {
        guard let limit = preferences.batteryTemperatureLimit,
              let celsius = batteryTemperature.celsius(),
              celsius >= Double(limit)
        else {
            return nil
        }
        return Int(celsius.rounded())
    }

    private func safetyChanged() async {
        await renew()
    }

    // A held Mac never sleeps, so the lock and the display sleep that come with sleep never happen.
    // With an external display the user works on it, as in macOS's own clamshell mode, so both are
    // left out.
    private func lidChanged(closed: Bool) {
        guard closed, isHolding, !externalDisplays.isConnected() else { return }
        if preferences.lockOnLidCloseEnabled, screenLocker.isAvailable {
            screenLocker.lock()
        }
        displaySleeper.sleepDisplays()
    }

    private func powerSourceChanged() async {
        await renew()
    }

    // MARK: - Holding

    private func startHold(as mode: MainSwitch, bySchedule: Bool) async throws {
        if let celsius = batteryTooHot() {
            throw BatteryTooHot(celsius: celsius)
        }
        try await helper.prepareForSession()
        let startedWall = wallClock()
        try await sessions.startSession(leaseSeconds: leaseSeconds, safety: preferences.helperSettings)
        isHolding = true
        holdStartedWall = startedWall
        holdMode = mode
        holdStartedAt = now()
        idleSince = nil
        graceEndsAt = nil
        registry.clearFinished()
        activity.begin()
        updateScreenAssertion(enabled: preferences.keepScreenOnEnabled)
        activityLog.record(bySchedule ? .modeOnBySchedule(mode) : .modeOn(mode))
        startRenewals()
        await updatePauseState()
    }

    /// Ends the hold and the helper's session for `reason`. Returns false when the helper had already
    /// stopped the session, for a protection or the timer; that stop is reported instead.
    @discardableResult
    private func endHold(reason: ModeOffReason) async -> Bool {
        let since = holdStartedWall
        let mode = await stopHolding()
        if let record = await takeStopReason(since: since) {
            report(record, mode: mode)
            holdEnded(blocksRestart: true)
            return false
        }
        let stop = RunStop(mode: mode, reason: reason, time: wallClock())
        noteStop(stop)
        holdEnded(blocksRestart: stop.blocksRestart)
        return true
    }

    /// Releases the hold, ends the helper's session and returns the position the hold ran under.
    /// The session's last events are taken before it ends.
    private func stopHolding() async -> MainSwitch {
        let mode = holdMode
        await recordIdleEvents()
        releaseHold()
        do {
            try await sessions.endSession()
        } catch {
            message = .failed(error.localizedDescription)
        }
        return mode
    }

    private func releaseHold() {
        renewalTask?.cancel()
        renewalTask = nil
        isHolding = false
        isPaused = false
        holdStartedAt = nil
        holdStartedWall = nil
        graceEndsAt = nil
        idleSince = nil
        keepAwakeUntil = nil
        workedDuringHold = false
        displayAssertion.release()
        activity.end()
    }

    /// After a stop that blocks a restart, On falls back to Automatic, which waits until no session
    /// works. A hold Wake at started from Off returns the switch to Off.
    private func holdEnded(blocksRestart: Bool) {
        if returnsToOffAfterHold {
            returnsToOffAfterHold = false
            mode = .off
            stopChecks()
            return
        }
        guard blocksRestart else { return }
        restartBlocked = true
        if mode == .on {
            mode = .automatic
            preferences.mainSwitch = .automatic
        }
    }

    private func updateScreenAssertion(enabled: Bool) {
        if enabled, isHolding {
            try? displayAssertion.acquire()
        } else {
            displayAssertion.release()
        }
    }

    // MARK: - Reporting

    /// Asks the helper whether the session is paused and announces a new pause.
    private func updatePauseState() async {
        guard let status = try? await sessions.sessionStatus(), isHolding else { return }
        let wasPaused = isPaused
        isPaused = status.paused
        if isPaused && !wasPaused {
            notifier.post(title: PauseNotice.title, body: PauseNotice.body)
            activityLog.record(.paused)
        } else if !isPaused && wasPaused {
            activityLog.record(.resumed)
        }
    }

    /// Writes what the helper saw during the idle count, at the times it saw it. The log only informs,
    /// so a failed call is dropped.
    private func recordIdleEvents() async {
        guard let events = try? await idleEvents.takeIdleEvents() else { return }
        for event in events {
            activityLog.record(ActivityEvent(event.cause), at: event.time)
        }
    }

    private func requestNotificationAuthorization() {
        guard !requestedAuthorization else { return }
        requestedAuthorization = true
        notifier.requestAuthorization()
    }

    /// The reason the helper last ended a session, cleared at the helper; nil when there is none.
    /// A record from before `since` belongs to an earlier hold and is cleared without being returned.
    private func takeStopReason(since: Date? = nil) async -> StopRecord? {
        let record: StopRecord?
        do {
            record = try await sessions.lastStopReason()
        } catch {
            return nil
        }
        guard let record else { return nil }
        do {
            try await sessions.clearStopReason()
        } catch {
            message = .failed(error.localizedDescription)
        }
        if let since, record.time < since {
            return nil
        }
        return record
    }

    // The window shows the text too, so it is seen even without notification permission.
    private func report(_ record: StopRecord, mode: MainSwitch) {
        let body = StopNotice.body(for: record)
        notifier.postStop(title: StopNotice.title, body: body)
        message = .turnedOff(body)
        let reason = ModeOffReason.stopped(
            record.reason,
            batteryPercent: record.batteryPercent,
            idleMinutes: record.idleMinutes,
            timerSeconds: record.reason == .timer ? preferences.timerLimit : nil
        )
        // The helper's time, since a stop found after the Mac woke happened before it slept.
        noteStop(RunStop(mode: mode, reason: reason, time: record.time))
    }

    private func noteStop(_ stop: RunStop) {
        lastStop = stop
        activityLog.record(.modeOff(stop.mode, stop.reason), at: stop.time)
    }

    // MARK: - Tasks

    private func busy(_ work: () async throws -> Void) async rethrows {
        isBusy = true
        defer { isBusy = false }
        try await work()
    }

    private func startRenewals() {
        renewalTask?.cancel()
        renewalTask = repeating(renewalSleep) { await $0.renew() }
    }

    private func startChecks() {
        guard checkTask == nil else { return }
        checkTask = repeating(timerCheckSleep) { await $0.check() }
    }

    private func stopChecks() {
        checkTask?.cancel()
        checkTask = nil
        graceEndsAt = nil
        idleSince = nil
    }

    private func repeating(
        _ sleep: @escaping () async throws -> Void,
        _ action: @escaping (ModeController) async -> Void
    ) -> Task<Void, Never> {
        Task { [weak self] in
            while true {
                do {
                    try await sleep()
                } catch {
                    return
                }
                guard !Task.isCancelled, let self else { return }
                await action(self)
            }
        }
    }
}
