/// The main switch: whether a Mac with its lid closed stays awake.
public enum MainSwitch: String, CaseIterable {
    /// The Mac sleeps as usual.
    case off
    /// A closed Mac stays awake while a session works and sleeps a set time after the work ends.
    case automatic
    /// A closed Mac stays awake until the user turns it off or a protection or the timer cap stops it.
    case on

    /// The position's name as the switch shows it, for texts that name it.
    public var name: String {
        switch self {
        case .off: return String(localized: "Off")
        case .automatic: return String(localized: "Automatic")
        case .on: return String(localized: "On")
        }
    }

    /// The position the app takes at launch for a stored one. On is never restored, so a Mac
    /// does not stay awake after a restart only because the switch was left on.
    public var atLaunch: MainSwitch {
        self == .on ? .automatic : self
    }
}
