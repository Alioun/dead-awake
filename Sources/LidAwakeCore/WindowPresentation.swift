import Foundation
import LidAwakeShared

/// A session as one line: its name, the project folder when known, and its state. A working build
/// is named by what runs, such as "Build running: swift-frontend", so its name stands alone.
public enum SessionLine {
    public static func text(for session: WorkSession) -> String {
        if session.kind == .build, session.state == .working, session.projectFolder == nil {
            return session.name
        }
        let state = stateText(session.state)
        guard let folder = session.projectFolder.map({ URL(fileURLWithPath: $0).lastPathComponent }), !folder.isEmpty else {
            return String(localized: "\(session.name): \(state)")
        }
        return String(localized: "\(session.name) · \(folder): \(state)")
    }

    public static func stateText(_ state: WorkSession.State) -> String {
        switch state {
        case .working: return String(localized: "working")
        case .waiting: return String(localized: "waiting")
        case .finished: return String(localized: "finished")
        }
    }
}

/// How a message in the window looks: what it asks of the user.
public enum MessageKind: Equatable {
    /// The user has to take a step.
    case actionNeeded
    /// Something did not work.
    case error
    /// The app reports what happened.
    case info
}

/// A message about the helper after Automatic or On was chosen, with the action it offers.
public enum HelperPrompt: Equatable {
    /// The root tool needs the user's approval with the admin prompt.
    case approval
    /// The app was updated and its root tool needs approving again.
    case toolUpdate
    case moveToApplications
    case failed(String)

    public enum Action: Equatable {
        case approve
        case tryAgain
    }

    public var kind: MessageKind {
        switch self {
        case .approval, .toolUpdate, .moveToApplications: return .actionNeeded
        case .failed: return .error
        }
    }

    public var title: String {
        switch self {
        case .approval, .toolUpdate: return String(localized: "Approval needed")
        case .moveToApplications: return String(localized: "Move Dead Awake to Applications")
        case .failed: return String(localized: "The helper did not start")
        }
    }

    public var text: String {
        text(forWake: false)
    }

    /// For Wake at the approval texts promise nothing about the mode: it does not turn on.
    public func text(forWake: Bool) -> String {
        switch self {
        case .approval where forWake:
            return String(localized: "Dead Awake needs your administrator password once to install the tool that changes sleep settings.")
        case .approval:
            return String(
                localized: "Dead Awake needs your administrator password once to install the tool that changes sleep settings. The mode turns on as soon as you approve."
            )
        case .toolUpdate where forWake:
            return String(localized: "Dead Awake was updated and needs your administrator password to update the tool that changes sleep settings.")
        case .toolUpdate:
            return String(
                localized: "Dead Awake was updated and needs your administrator password to update the tool that changes sleep settings. The mode turns on as soon as you approve."
            )
        case .moveToApplications:
            return String(localized: "Dead Awake needs to be in the Applications folder to keep the Mac awake.")
        case .failed(let message):
            return message
        }
    }

    public var action: Action? {
        switch self {
        case .approval, .toolUpdate: return .approve
        case .moveToApplications: return nil
        case .failed: return .tryAgain
        }
    }

    public var actionTitle: String? {
        switch action {
        case .approve: return String(localized: "Approve")
        case .tryAgain: return String(localized: "Try Again")
        case nil: return nil
        }
    }
}

/// What the mode controller last has to say: a failure or the reason a mode ended.
public enum ModeMessage: Equatable {
    /// A mode was refused: a protection or the helper stood in the way.
    case couldNotTurnOn(String)
    /// A mode ended on its own and the helper or the app gave the reason.
    case turnedOff(String)
    /// A hold ended because the helper stopped answering or failed.
    case turnedOffWithError(String)
    /// The helper failed at something other than starting or keeping a mode.
    case failed(String)
    /// A session left by an earlier run of the app was ended at launch.
    case restarted

    public var kind: MessageKind {
        switch self {
        case .turnedOff, .restarted: return .info
        case .couldNotTurnOn, .turnedOffWithError, .failed: return .error
        }
    }

    public var title: String {
        switch self {
        case .couldNotTurnOn: return String(localized: "Could not turn on")
        case .turnedOff, .turnedOffWithError, .restarted: return String(localized: "Dead Awake turned off")
        case .failed: return String(localized: "Something went wrong")
        }
    }

    public var text: String {
        switch self {
        case .couldNotTurnOn(let text), .turnedOff(let text), .turnedOffWithError(let text), .failed(let text):
            return text
        case .restarted:
            return String(localized: "Dead Awake was restarted. Turn the mode on again if you need it.")
        }
    }
}

/// One notice in the window's message block.
public struct WindowMessage: Equatable, Identifiable {
    public enum Source: Equatable {
        case helper
        case mode
        case autoLogout
        case update
    }

    public let source: Source
    public let kind: MessageKind
    public let title: String
    public let text: String
    /// A smaller line under the text.
    public let hint: String?
    public let action: HelperPrompt.Action?
    public let actionTitle: String?

    public var id: Source { source }

    /// Only the automatic logout warning can be closed.
    public var isDismissible: Bool { source == .autoLogout }

    /// The notices to show, helper first, then the mode, the logout warning and the update;
    /// empty when there is nothing to say. The pause takes the mode's place while the mode has
    /// nothing else to say.
    public static func list(
        helper: HelperPrompt?,
        helperForWake: Bool = false,
        mode: ModeMessage?,
        isPausedOnBattery: Bool = false,
        timerIsOn: Bool = false,
        autoLogout: AutoLogoutNotice? = nil,
        update: UpdateNotice? = nil
    ) -> [WindowMessage] {
        var messages: [WindowMessage] = []
        if let helper {
            messages.append(WindowMessage(
                source: .helper,
                kind: helper.kind,
                title: helper.title,
                text: helper.text(forWake: helperForWake),
                hint: nil,
                action: helper.action,
                actionTitle: helper.actionTitle
            ))
        }
        if let mode {
            messages.append(WindowMessage(
                source: .mode,
                kind: mode.kind,
                title: mode.title,
                text: mode.text,
                hint: nil,
                action: nil,
                actionTitle: nil
            ))
        } else if isPausedOnBattery {
            messages.append(WindowMessage(
                source: .mode,
                kind: .info,
                title: PauseNotice.title,
                text: PauseNotice.windowText(timerIsOn: timerIsOn),
                hint: nil,
                action: nil,
                actionTitle: nil
            ))
        }
        if let autoLogout {
            messages.append(WindowMessage(
                source: .autoLogout,
                kind: .info,
                title: autoLogout.title,
                text: autoLogout.text,
                hint: autoLogout.hint,
                action: nil,
                actionTitle: String(localized: "Open System Settings")
            ))
        }
        if let update {
            messages.append(WindowMessage(
                source: .update,
                kind: .info,
                title: String(localized: "Update available"),
                text: String(localized: "Dead Awake \(update.latest) is available. You have \(update.current)."),
                hint: nil,
                action: nil,
                actionTitle: String(localized: "Download")
            ))
        }
        return messages
    }
}

public enum DurationFormat {
    /// Whole minutes, rounded up: "45 min", "2 h", "1 h 20 min".
    public static func remaining(_ seconds: Int) -> String {
        let minutes = (seconds + 59) / 60
        let hours = minutes / 60
        let rest = minutes % 60
        switch (hours, rest) {
        case (0, _): return String(localized: "\(rest) min")
        case (_, 0): return String(localized: "\(hours) h")
        default: return String(localized: "\(hours) h \(rest) min")
        }
    }

    /// The label of a timer choice in the menu.
    public static func choice(_ seconds: Int) -> String {
        switch seconds {
        case 1800: return String(localized: "30 min")
        case 3600: return String(localized: "1 hour")
        case 7200: return String(localized: "2 hours")
        case 14_400: return String(localized: "4 hours")
        case 28_800: return String(localized: "8 hours")
        default: return remaining(seconds)
        }
    }

    public static func percent(_ value: Int) -> String {
        String(localized: "\(value)%")
    }

    public static func celsius(_ value: Int) -> String {
        String(localized: "\(value) °C")
    }

    /// Always in minutes, so 60 stays "60 min".
    public static func minutes(_ value: Int) -> String {
        String(localized: "\(value) min")
    }
}

public enum MenuChoices {
    /// Keeps a stored value that is not one of the choices visible and selectable.
    public static func list(_ choices: [Int], current: Int) -> [Int] {
        choices.contains(current) ? choices : (choices + [current]).sorted()
    }
}
