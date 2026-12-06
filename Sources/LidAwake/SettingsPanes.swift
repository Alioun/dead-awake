import AppKit
import LidAwakeCore
import LidAwakeShared
import SwiftUI

/// The wait before a closed Mac sleeps, the screen, Wake at, launch at login, updates, the
/// command line tool, and the What's new and How to use Dead Awake windows.
struct GeneralSettingsPane: View {
    @ObservedObject var preferences: SafetyPreferences
    @ObservedObject var wakePreferences: WakePreferences
    @ObservedObject var wake: WakeScheduler
    @ObservedObject var launchAtLogin: LaunchAtLogin
    @ObservedObject var updates: UpdateChecker
    @ObservedObject var powerStatus: PowerStatus
    @ObservedObject var commandLineTool: CommandLineToolInstaller
    let helperSetup: HelperSetup
    var openWhatsNew: () -> Void = {}
    var openHowToUse: () -> Void = {}

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    ChoicePicker(
                        label: "Sleep after the work ends",
                        selection: $preferences.workEndGraceMinutes,
                        choices: MenuChoices.list(SafetyPreferences.workEndGraceChoices, current: preferences.workEndGraceMinutes),
                        title: DurationFormat.minutes
                    )
                } label: {
                    Text("Sleep after the work ends")
                    Text("In Automatic, with the lid closed")
                }
                Toggle("Keep the screen on while the lid is open", isOn: $preferences.keepScreenOnEnabled)
                    .toggleStyle(.switch)
                wakeRow
            }
            Section {
                Toggle(isOn: Binding(get: { launchAtLogin.isEnabled }, set: { launchAtLogin.setEnabled($0) })) {
                    Text("Launch at login")
                    if let notice = launchAtLogin.notice {
                        Text(notice.text)
                    }
                }
                .toggleStyle(.switch)
                .disabled(!launchAtLogin.isInApplications)
                Toggle("Check for updates", isOn: $updates.isEnabled)
                    .toggleStyle(.switch)
                commandLineToolRow
            }
            Section {
                HStack(spacing: 8) {
                    Button("What's new", action: openWhatsNew)
                    Button("How to use Dead Awake", action: openHowToUse)
                    Spacer(minLength: 0)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var wakeRow: some View {
        LabeledContent {
            HStack(spacing: 10) {
                DatePicker(
                    "Wake at",
                    selection: Binding(
                        get: { WakeRow.date(minuteOfDay: wakePreferences.wakeMinuteOfDay) },
                        set: { wakePreferences.wakeMinuteOfDay = WakeRow.minuteOfDay(of: $0) }
                    ),
                    displayedComponents: .hourAndMinute
                )
                .datePickerStyle(.stepperField)
                .labelsHidden()
                .fixedSize()
                Toggle("Wake at", isOn: Binding(get: { wakePreferences.wakeEnabled }, set: setWakeEnabled))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
        } label: {
            Text("Wake at")
            Text(wakeDetail)
            if SettingNotice.showsWakeOnBattery(wakeEnabled: wakePreferences.wakeEnabled, power: powerStatus.reading.source) {
                Text(verbatim: SettingNotice.wakeOnBattery)
            }
        }
    }

    private var wakeDetail: LocalizedStringKey {
        switch WakeRow.detail(lastError: wake.lastError) {
        case .everyDay: return "If the Mac is asleep, every day, on power only"
        case .couldNotSet: return "Could not set the wake"
        }
    }

    private func setWakeEnabled(_ isOn: Bool) {
        wakePreferences.wakeEnabled = isOn
        if isOn {
            Task { await helperSetup.requestWake() }
        } else {
            helperSetup.cancelWake()
        }
    }

    @ViewBuilder
    private var commandLineToolRow: some View {
        if commandLineTool.isInstalled {
            LabeledContent {
                Image(systemName: "checkmark")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            } label: {
                Text("Command line tool installed")
                Text(verbatim: CommandLineToolLink.installedPath)
            }
            .accessibilityElement(children: .combine)
        } else {
            LabeledContent {
                Button("Install command line tool") {
                    commandLineTool.install()
                }
            } label: {
                Text(verbatim: "dead-awake")
                Text(commandLineTool.failure ?? CommandLineToolLink.installedPath)
            }
        }
    }
}

/// Heat, battery, the timer cap and the screen lock. They apply to every run, in Automatic and in On.
struct ProtectionsSettingsPane: View {
    @ObservedObject var controller: ModeController
    @ObservedObject var preferences: SafetyPreferences
    @ObservedObject var powerStatus: PowerStatus

    var body: some View {
        let hasBattery = !SettingNotice.hasNoBattery(powerStatus.reading.battery)
        let batteryLimitUsable = preferences.batteryLimitApplies && hasBattery
        Form {
            Section {
                Toggle(isOn: $preferences.thermalProtectionEnabled) {
                    Text("Stop when the Mac gets hot")
                    Text("Ends the session under thermal pressure")
                }
                .toggleStyle(.switch)
                LabeledContent {
                    HStack(spacing: 10) {
                        ChoicePicker(
                            label: "Battery temperature limit",
                            selection: $preferences.batteryTemperatureLimitCelsius,
                            choices: MenuChoices.list(
                                SafetyPreferences.batteryTemperatureChoices,
                                current: preferences.batteryTemperatureLimitCelsius
                            ),
                            title: DurationFormat.celsius
                        )
                        Toggle("Stop when the battery gets hot", isOn: $preferences.batteryTemperatureLimitEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                } label: {
                    Text("Stop when the battery gets hot")
                    Text("At or above the limit")
                }
                .disabled(!hasBattery)
            }
            Section {
                Toggle(isOn: $preferences.chargingOnlyEnabled) {
                    Text("Only while charging")
                    Text("Pauses on battery, resumes on power")
                    if !hasBattery {
                        Text(verbatim: SettingNotice.noBattery)
                    }
                }
                .toggleStyle(.switch)
                .disabled(!hasBattery)
                LabeledContent {
                    HStack(spacing: 10) {
                        ChoicePicker(
                            label: "Battery limit",
                            selection: $preferences.batteryLimitPercent,
                            choices: MenuChoices.list(SafetyPreferences.batteryLimitChoices, current: preferences.batteryLimitPercent),
                            title: DurationFormat.percent
                        )
                        Toggle("Stop on low battery", isOn: $preferences.batteryLimitEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                } label: {
                    Text("Stop on low battery")
                    Text(preferences.batteryLimitApplies
                        ? "When the charge drops below the limit"
                        : "Not used with Only while charging")
                }
                .disabled(!batteryLimitUsable)
            }
            Section {
                LabeledContent {
                    HStack(spacing: 10) {
                        ChoicePicker(
                            label: "Turn off after",
                            selection: $preferences.timerSeconds,
                            choices: MenuChoices.list(SafetyPreferences.timerChoices, current: preferences.timerSeconds),
                            title: DurationFormat.choice
                        )
                        Toggle("Turn off after", isOn: $preferences.timerEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                } label: {
                    Text("Turn off after")
                    Text("Counts from the start of each run")
                }
                Toggle(isOn: $preferences.lockOnLidCloseEnabled) {
                    Text("Lock screen when the lid closes")
                    if let notice = controller.screenLockNotice {
                        Text(verbatim: notice)
                    }
                }
                .toggleStyle(.switch)
            }
        }
        .formStyle(.grouped)
    }
}

/// A pop-up menu of numeric choices, each shown with `title`.
private struct ChoicePicker: View {
    let label: LocalizedStringKey
    @Binding var selection: Int
    let choices: [Int]
    let title: (Int) -> String

    var body: some View {
        Picker(label, selection: $selection) {
            ForEach(choices, id: \.self) { value in
                Text(verbatim: title(value)).tag(value)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
    }
}
