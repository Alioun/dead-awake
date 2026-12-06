import AppIntents
import LidAwakeCore

// The three actions Dead Awake adds to Shortcuts. They run in the app and do what the
// dead-awake command line tool does, through `Automation`.

/// A position of the main switch, as the Set Mode action offers it.
enum ShortcutMode: String, AppEnum {
    case off
    case automatic
    case on

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Mode"
    static var caseDisplayRepresentations: [ShortcutMode: DisplayRepresentation] = [
        .off: "Off",
        .automatic: "Automatic",
        .on: "On",
    ]

    var mainSwitch: MainSwitch {
        switch self {
        case .off: return .off
        case .automatic: return .automatic
        case .on: return .on
        }
    }
}

struct SetModeIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Mode"
    static var description = IntentDescription("Moves the main switch to Off, Automatic or On.")

    @Parameter(title: "Mode")
    var mode: ShortcutMode

    static var parameterSummary: some ParameterSummary {
        Summary("Set the mode to \(\.$mode)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await AppAutomation.shared().setMode(mode.mainSwitch)
        return .result()
    }
}

struct GetStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Status"
    static var description = IntentDescription("Returns the mode, the power state and the sessions as JSON, the same as dead-awake status --json.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let json = await AppAutomation.shared().statusJSON()
        return .result(value: json)
    }
}

struct KeepAwakeIntent: AppIntent {
    static var title: LocalizedStringResource = "Keep Awake for Minutes"
    static var description = IntentDescription("Keeps the Mac awake for a number of minutes, even with no work running. The timer cap and the protections still end it. When the switch is Off, it moves to Automatic first.")

    @Parameter(title: "Minutes", default: 60, inclusiveRange: (1, 1440))
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Keep the Mac awake for \(\.$minutes) minutes")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await AppAutomation.shared().keepAwake(minutes: minutes)
        return .result()
    }
}
