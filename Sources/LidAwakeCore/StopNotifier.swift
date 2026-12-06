import Foundation
import LidAwakeShared
import UserNotifications

/// Where the mode controller sends what it has to tell the user.
@MainActor
public protocol StopNotifying: AnyObject {
    func requestAuthorization()
    func post(title: String, body: String)
    /// A protection, the timer cap or an error ended the hold.
    func postStop(title: String, body: String)
    /// The last working session stopped during a hold; the Mac sleeps in `seconds` unless new
    /// work starts.
    func workEnded(sleepsIn seconds: TimeInterval)
}

extension StopNotifying {
    public func postStop(title: String, body: String) {
        post(title: title, body: body)
    }

    public func workEnded(sleepsIn seconds: TimeInterval) {}
}

public enum StopNotice {
    public static let title = String(localized: "Dead Awake turned off")

    public static func body(for record: StopRecord) -> String {
        switch record.reason {
        case .timer:
            return String(localized: "The timer ran out.")
        case .battery:
            guard let percent = record.batteryPercent else {
                return String(localized: "The battery dropped below the limit.")
            }
            return String(localized: "The battery dropped to \(percent)%.")
        case .batteryUnreadable:
            return String(localized: "The battery level could not be read.")
        case .thermal:
            return String(localized: "The Mac got too hot.")
        case .thermalUnreadable:
            return String(localized: "The thermal state could not be read.")
        case .powerUnreadable:
            return String(localized: "The power source could not be read.")
        case .leaseExpired:
            return String(localized: "Dead Awake closed unexpectedly, so normal sleep was restored.")
        case .idle:
            guard let minutes = record.idleMinutes else {
                return String(localized: "Nothing was working for a while.")
            }
            return String(localized: "Nothing was working for \(minutes) minutes.")
        }
    }
}

/// The texts for stops the app decides, beside the helper's in `StopNotice`.
public enum RunStopNotice {
    public static func workDone(minutes: Int) -> String {
        String(localized: "No session worked for \(minutes) min, so the Mac may sleep.")
    }

    public static func batteryHot(celsius: Int) -> String {
        String(localized: "The battery reached \(celsius) °C.")
    }
}

/// The text shown when the Mac could not be kept awake.
public enum RefusalNotice {
    /// The helper words a refusal in English. The result code names the protection; the helper's text,
    /// fixed for the build the app runs with, tells its cases apart. Any other text is shown as it is.
    public static func text(for error: Error) -> String {
        guard case HelperError.helper(let code, let message) = error else { return error.localizedDescription }
        switch code {
        case .thermalLimitReached:
            if message == "The thermal state could not be read." {
                return String(localized: "The thermal state could not be read.")
            }
            if message.hasPrefix("The Mac is too hot") {
                return String(localized: "The Mac got too hot.")
            }
        case .batteryLimitReached:
            if message == "The battery level could not be read." {
                return String(localized: "The battery level could not be read.")
            }
            if message == "The power source could not be read." {
                return String(localized: "The power source could not be read.")
            }
            if let (percent, limit) = batteryLimit(in: message) {
                return String(localized: "The battery is at \(percent)%, at or below the \(limit)% limit.")
            }
        case .powerUnreadable:
            if message == "The power source could not be read." {
                return String(localized: "The power source could not be read.")
            }
        default:
            break
        }
        return message
    }

    private static func batteryLimit(in message: String) -> (Int, Int)? {
        let pattern = try! NSRegularExpression(pattern: "^The battery is at (\\d+)%, at or below the (\\d+)% limit\\.$")
        guard let match = pattern.firstMatch(in: message, range: NSRange(message.startIndex..., in: message)),
              let percent = Range(match.range(at: 1), in: message).flatMap({ Int(message[$0]) }),
              let limit = Range(match.range(at: 2), in: message).flatMap({ Int(message[$0]) }) else { return nil }
        return (percent, limit)
    }
}

public enum PauseNotice {
    public static let title = String(localized: "Dead Awake paused")
    public static let body = String(localized: "Running on battery. It resumes when you plug in.")
    /// The window's banner while the pause lasts. The helper counts the timer from the start of the
    /// session, pause included.
    public static func windowText(timerIsOn: Bool) -> String {
        let text = String(localized: "Only while charging is on, so the Mac sleeps as usual until power is connected.")
        return timerIsOn ? String(localized: "\(text) The timer keeps counting.") : text
    }
}

public enum ScreenLockNotice {
    public static let unavailable = String(localized: "Screen lock is not available on this macOS version.")
}

@MainActor
public final class UserNotificationNotifier: NSObject, StopNotifying, LocalNotifying, UNUserNotificationCenterDelegate {
    /// The category of notifications that carry Keep awake 30 min and Sleep now.
    static let choicesCategory = "alert-choices"

    public var onCommand: ((AlertCommand) -> Void)?

    override public init() {
        super.init()
    }

    public func requestAuthorization() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([Self.categoryWithChoices()])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    public func post(title: String, body: String) {
        post(title: title, body: body, offersChoices: false)
    }

    public func post(title: String, body: String, offersChoices: Bool) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if offersChoices {
            center.setNotificationCategories([Self.categoryWithChoices()])
            content.categoryIdentifier = Self.choicesCategory
        }
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    private static func categoryWithChoices() -> UNNotificationCategory {
        UNNotificationCategory(
            identifier: choicesCategory,
            actions: AlertCommand.allCases.map {
                UNNotificationAction(identifier: $0.rawValue, title: $0.label, options: [])
            },
            intentIdentifiers: [],
            options: []
        )
    }

    // A menu bar app counts as frontmost while its window is open; show the banner anyway.
    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let action = response.actionIdentifier
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let command = AlertCommand(rawValue: action) {
                    self.onCommand?(command)
                }
            }
        }
        completionHandler()
    }
}
