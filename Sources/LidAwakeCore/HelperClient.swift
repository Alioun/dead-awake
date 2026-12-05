import Combine
import Foundation
import LidAwakeShared

/// Where the setup stands, checked in this order: the sudoers rule, the root tool, the agent.
public enum HelperState: Equatable {
    /// The user has not approved the root tool with the admin prompt.
    case notApproved
    /// The root tool is missing or comes from another build; approving again replaces it.
    case toolOutdated
    /// The agent is not registered.
    case notInstalled
    case ready
    case error(String)
    /// The agent runs another protocol version or build, or its plist is stale; registering again replaces it.
    case outdated
}

/// Whether the running helper was started from the same executable as the one in this bundle.
public enum HelperBuildStatus: Equatable {
    case current
    case stale
    /// Either identifier could not be read.
    case unknown

    /// The field `--helper-status` prints.
    public var statusField: String {
        switch self {
        case .current: return "build=current"
        case .stale: return "build=stale"
        case .unknown: return "build=unknown"
        }
    }
}

@MainActor
public protocol HelperPreparing: AnyObject {
    /// Reinstalls an outdated helper; throws when the helper still cannot serve a session.
    func prepareForSession() async throws
    func isReady() async -> Bool
}

@MainActor
public final class HelperClient: ObservableObject, HelperPreparing {
    @Published public private(set) var state: HelperState = .notInstalled
    @Published public private(set) var isBusy = false

    private let service: HelperService
    private let tool: ToolApproving
    private let connection: HelperConnecting
    private let bundleURL: URL
    private let expectedVersion: Int
    private let reinstallDelay: () async -> Void
    private let bundledBuild: () -> String?

    public init(
        service: HelperService = LaunchAgentHelperService(),
        tool: ToolApproving = SudoToolApproval(),
        connection: HelperConnecting = XPCHelperConnection(),
        bundleURL: URL = Bundle.main.bundleURL,
        expectedVersion: Int = HelperConstants.protocolVersion,
        reinstallDelay: @escaping () async -> Void = { try? await Task.sleep(nanoseconds: 2_000_000_000) },
        bundledBuild: (() -> String?)? = nil
    ) {
        self.service = service
        self.tool = tool
        self.connection = connection
        self.bundleURL = bundleURL
        self.expectedVersion = expectedVersion
        self.reinstallDelay = reinstallDelay
        self.bundledBuild = bundledBuild ?? {
            HelperBuild.identifier(ofFile: HelperBuild.executableURL(inBundle: bundleURL))
        }
    }

    public var isInApplications: Bool {
        bundleURL.resolvingSymlinksInPath().deletingLastPathComponent().path == "/Applications"
    }

    /// False when the agent plist names another copy of the app or differs from the one this build writes.
    /// launchd keeps the job description from load time, so a changed plist needs a new registration.
    public var isRegistrationCurrent: Bool {
        service.registration != .stale
    }

    /// A helper keeps running its old code after the app is replaced, until it exits on its own.
    public func buildStatus() async -> HelperBuildStatus {
        guard let bundled = bundledBuild(),
              let running = try? await connection.buildIdentifier() else { return .unknown }
        return running == bundled ? .current : .stale
    }

    public func toolStatus() -> ToolStatus {
        tool.status()
    }

    public func refresh() async {
        state = await currentState()
    }

    /// Reregisters a registered helper whose protocol version, plist or build is out of date.
    public func updateIfOutdated() async {
        await refresh()
        if case .outdated = state {
            await install()
        }
    }

    public func install() async {
        await perform {
            guard self.isInApplications else {
                throw HelperError.notInApplications
            }
            if self.service.registration != .notRegistered {
                if await self.agentState() == .ready {
                    return
                }
                try await self.service.unregister()
                await self.reinstallDelay()
            }
            try self.service.register()
        }
    }

    /// Shows the admin prompt that installs the root tool and the sudoers rule.
    public func approve() async -> ToolApprovalResult {
        guard isInApplications else {
            state = .error(HelperError.notInApplications.localizedDescription)
            return .failed(HelperError.notInApplications.localizedDescription)
        }
        isBusy = true
        defer { isBusy = false }
        let result = await tool.approve()
        state = await currentState()
        return result
    }

    /// Cancels the helper's wakes through `wakes` first, so the Mac stops waking once the helper is
    /// gone; a failure there does not keep the helper registered.
    public func uninstall(cancelingWakesWith wakes: ScheduledWakeService? = nil) async {
        await perform {
            if let wakes, self.service.registration != .notRegistered,
               (try? await self.connection.protocolVersion()) == self.expectedVersion {
                try? await wakes.setScheduledWake(minuteOfDay: ScheduledWake.off)
            }
            try await self.service.unregister()
        }
    }

    public func prepareForSession() async throws {
        await updateIfOutdated()
        switch state {
        case .ready:
            return
        case .notInstalled:
            throw HelperError.notReady(String(localized: "Install the helper to run with the lid closed."))
        case .notApproved, .toolOutdated:
            throw HelperError.notReady(String(localized: "Approve Dead Awake with your administrator password first."))
        case .outdated:
            throw HelperError.notReady(String(localized: "The helper could not be updated."))
        case .error(let message):
            throw HelperError.notReady(message)
        }
    }

    public func isReady() async -> Bool {
        await refresh()
        return state == .ready
    }

    private func perform(_ action: () async throws -> Void) async {
        isBusy = true
        defer { isBusy = false }
        do {
            try await action()
            state = await currentState()
        } catch {
            state = .error(error.localizedDescription)
        }
    }

    private func currentState() async -> HelperState {
        switch tool.status() {
        case .notApproved: return .notApproved
        case .outdated: return .toolOutdated
        case .current: return await agentState()
        }
    }

    private func agentState() async -> HelperState {
        switch service.registration {
        case .notRegistered:
            return .notInstalled
        case .stale:
            // The plist may name a helper that moved or was deleted with an old copy of the app,
            // so no XPC reply is needed to know that it must be registered again.
            return .outdated
        case .enabled:
            do {
                guard try await connection.protocolVersion() == expectedVersion else { return .outdated }
                // An unreadable build counts as current, so a failed read never blocks a session.
                return await buildStatus() == .stale ? .outdated : .ready
            } catch {
                return .error(error.localizedDescription)
            }
        }
    }
}
