import Combine
import Foundation

/// A release number: one to four dot-separated numbers, compared numerically.
public struct AppVersion: Comparable, CustomStringConvertible {
    public let components: [Int]
    /// The number as written, without a leading "v".
    public let description: String

    /// Accepts "1.2", "v1.2.3" and the like; anything else is nil.
    public init?(_ text: String) {
        let number = text.hasPrefix("v") ? String(text.dropFirst()) : text
        let parts = number.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return nil }
        var components: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(part) else {
                return nil
            }
            components.append(value)
        }
        self.components = components
        description = number
    }

    public static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        compare(lhs, rhs) == 0
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        compare(lhs, rhs) < 0
    }

    /// Missing components count as zero, so 1.0 equals 1.0.0.
    private static func compare(_ lhs: AppVersion, _ rhs: AppVersion) -> Int {
        for index in 0..<max(lhs.components.count, rhs.components.count) {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return left < right ? -1 : 1 }
        }
        return 0
    }

    /// CFBundleShortVersionString of the running app.
    public static var installedText: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}

public enum UpdateLinks {
    public static let latestRelease = URL(string: "https://api.github.com/repos/Alioun/dead-awake/releases/latest")!
    /// Opened by the Download button. Never taken from a server reply.
    public static let downloadPage = URL(string: "https://github.com/Alioun/dead-awake/releases/latest")!
    /// Answers with a redirect to the page of the latest release; only the redirect is read.
    public static let latestReleaseRedirect = URL(string: "https://github.com/Alioun/dead-awake/releases/latest")!
}

public enum ReleaseLookup: Equatable {
    /// The tag_name of the latest release, unchecked.
    case tag(String)
    /// The repository has no published release yet (404).
    case noReleases
}

public enum ReleaseLookupError: Error, Equatable {
    case timeout
    case offline
    case network
    case status(Int)
    case badResponse
    case badTag

    /// A short token for the --check-update line.
    public var reason: String {
        switch self {
        case .timeout: return "timeout"
        case .offline: return "offline"
        case .network: return "network"
        case .status(let code): return "http-\(code)"
        case .badResponse: return "bad-response"
        case .badTag: return "bad-tag"
        }
    }
}

public protocol ReleaseSource: Sendable {
    func latestRelease() async throws -> ReleaseLookup
}

/// Sends no cookies, credentials or data about the user and keeps nothing on disk.
struct GitHubRequest: Sendable {
    private let session: URLSession
    private let userAgent: String

    init(appVersion: String) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 15
        session = URLSession(configuration: configuration)
        userAgent = "DeadAwake/\(appVersion)"
    }

    func get(_ url: URL) async throws -> (status: Int, body: Data) {
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let reply = try await send(request, delegate: nil)
        return (reply.response.statusCode, reply.data)
    }

    /// A HEAD request that stops at the first redirect, so the address it points to is only read.
    func head(_ url: URL) async throws -> (status: Int, location: String?) {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        let reply = try await send(request, delegate: RedirectRefusal())
        return (reply.response.statusCode, reply.response.value(forHTTPHeaderField: "Location"))
    }

    private func send(_ request: URLRequest, delegate: URLSessionTaskDelegate?) async throws -> (data: Data, response: HTTPURLResponse) {
        var request = request
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: delegate)
        } catch let error as URLError {
            switch error.code {
            case .timedOut: throw ReleaseLookupError.timeout
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: throw ReleaseLookupError.offline
            default: throw ReleaseLookupError.network
            }
        } catch {
            throw ReleaseLookupError.network
        }
        guard let http = response as? HTTPURLResponse else { throw ReleaseLookupError.badResponse }
        return (data, http)
    }
}

/// Hands the redirect response itself back to the caller instead of following it.
final class RedirectRefusal: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

extension GitHubRequest: RedirectRequest {}

/// Asks GitHub for the latest release. Reads only tag_name from the reply.
public struct GitHubReleaseSource: ReleaseSource {
    private let request: GitHubRequest

    public init(appVersion: String = AppVersion.installedText) {
        request = GitHubRequest(appVersion: appVersion)
    }

    public func latestRelease() async throws -> ReleaseLookup {
        let reply = try await request.get(UpdateLinks.latestRelease)
        return try Self.lookup(status: reply.status, body: reply.body)
    }

    static func lookup(status: Int, body: Data) throws -> ReleaseLookup {
        switch status {
        case 200:
            struct Release: Decodable {
                let tag_name: String
            }
            guard let release = try? JSONDecoder().decode(Release.self, from: body) else {
                throw ReleaseLookupError.badResponse
            }
            return .tag(release.tag_name)
        case 404:
            return .noReleases
        default:
            throw ReleaseLookupError.status(status)
        }
    }
}

/// A HEAD request that does not follow redirects. Throws only `ReleaseLookupError`.
protocol RedirectRequest: Sendable {
    func head(_ url: URL) async throws -> (status: Int, location: String?)
}

/// Which way a release lookup got its answer.
public enum ReleaseOrigin: String, Sendable {
    /// The redirect of the github.com release page.
    case web
    /// api.github.com.
    case api
}

/// Reads the latest release from the redirect of the github.com release page, which has no
/// per-address request limit like api.github.com. Falls back to `fallback` when that redirect
/// gives no usable answer; a connection failure is reported as it is, since a second request
/// would fail the same way.
public struct WebFirstReleaseSource: ReleaseSource {
    private let request: RedirectRequest
    private let fallback: ReleaseSource

    public init(appVersion: String = AppVersion.installedText) {
        request = GitHubRequest(appVersion: appVersion)
        fallback = GitHubReleaseSource(appVersion: appVersion)
    }

    init(request: RedirectRequest, fallback: ReleaseSource) {
        self.request = request
        self.fallback = fallback
    }

    public func latestRelease() async throws -> ReleaseLookup {
        try await check().result.get()
    }

    public func check() async -> (result: Result<ReleaseLookup, Error>, origin: ReleaseOrigin) {
        do {
            if let lookup = try await webLookup() {
                return (.success(lookup), .web)
            }
        } catch {
            return (.failure(error), .web)
        }
        do {
            return (.success(try await fallback.latestRelease()), .api)
        } catch {
            return (.failure(error), .api)
        }
    }

    /// nil when the reply gives no usable answer.
    private func webLookup() async throws -> ReleaseLookup? {
        do {
            let reply = try await request.head(UpdateLinks.latestReleaseRedirect)
            return Self.lookup(status: reply.status, location: reply.location)
        } catch ReleaseLookupError.badResponse {
            return nil
        }
    }

    static func lookup(status: Int, location: String?) -> ReleaseLookup? {
        guard isRedirect(status), let location else { return nil }
        return lookup(location: location)
    }

    /// Accepts only https://github.com/Alioun/dead-awake/releases/tag/<tag>, or the releases
    /// list, which GitHub redirects to when there is no release.
    static func lookup(location: String) -> ReleaseLookup? {
        guard let parts = URLComponents(string: location), parts.scheme == "https", parts.host == "github.com",
              parts.port == nil, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil else { return nil }
        let list = "/Alioun/dead-awake/releases"
        let path = parts.percentEncodedPath
        if path == list { return .noReleases }
        guard path.hasPrefix(list + "/tag/") else { return nil }
        let tag = String(path.dropFirst(list.count + "/tag/".count))
        guard !tag.isEmpty, !tag.contains("/"), !tag.contains("%") else { return nil }
        return .tag(tag)
    }

    private static func isRedirect(_ status: Int) -> Bool {
        [301, 302, 303, 307, 308].contains(status)
    }
}

/// The outcome of one check, as `UpdateChecker` and --check-update use it.
public struct UpdateAnswer {
    public let result: Result<ReleaseLookup, Error>
    public let origin: ReleaseOrigin?

    public init(result: Result<ReleaseLookup, Error>, origin: ReleaseOrigin?) {
        self.result = result
        self.origin = origin
    }
}

public protocol UpdateSource: Sendable {
    func answer() async -> UpdateAnswer
}

/// A source that does not say which way it got its answer.
public struct ReleaseOnlyUpdateSource: UpdateSource {
    private let source: ReleaseSource

    public init(_ source: ReleaseSource) {
        self.source = source
    }

    public func answer() async -> UpdateAnswer {
        do {
            return UpdateAnswer(result: .success(try await source.latestRelease()), origin: nil)
        } catch {
            return UpdateAnswer(result: .failure(error), origin: nil)
        }
    }
}

extension WebFirstReleaseSource: UpdateSource {
    public func answer() async -> UpdateAnswer {
        let check = await check()
        return UpdateAnswer(result: check.result, origin: check.origin)
    }
}

/// The outcome of one --check-update run.
public enum UpdateCheckReport {
    /// `origin` adds "source=", the way that gave the answer.
    public static func line(
        result: Result<ReleaseLookup, Error>,
        current: String,
        origin: ReleaseOrigin? = nil
    ) -> (text: String, exitCode: Int32) {
        let report = plainLine(result: result, current: current)
        let text = origin.map { report.text + " source=\($0.rawValue)" } ?? report.text
        return (text, report.exitCode)
    }

    private static func plainLine(result: Result<ReleaseLookup, Error>, current: String) -> (text: String, exitCode: Int32) {
        func error(_ reason: String) -> (String, Int32) {
            ("update=error reason=\(reason) current=\(current)", 1)
        }
        guard let installed = AppVersion(current) else { return error("bad-current-version") }
        switch result {
        case .success(.noReleases):
            return ("update=none reason=no-releases current=\(current)", 0)
        case .success(.tag(let tag)):
            guard let latest = AppVersion(tag) else { return error(ReleaseLookupError.badTag.reason) }
            let state = latest > installed ? "available" : "none"
            return ("update=\(state) latest=\(latest) current=\(current)", 0)
        case .failure(let failure):
            return error((failure as? ReleaseLookupError)?.reason ?? "network")
        }
    }
}

/// The Update available banner.
public struct UpdateNotice: Equatable {
    public let latest: String
    public let current: String
}

/// Checks GitHub for a newer release at most once a day. Kept apart from `SafetyPreferences`:
/// nothing here reaches the helper.
@MainActor
public final class UpdateChecker: ObservableObject {
    public static let enabledKey = "updateCheckEnabled"
    public static let lastCheckKey = "updateLastCheck"
    /// The app version that made the last check. A different version checks at once, so an
    /// update does not wait out the day the previous version started.
    public static let lastCheckVersionKey = "updateLastCheckVersion"
    public static let latestVersionKey = "updateLatestVersion"

    public static let interval: TimeInterval = 24 * 60 * 60
    public static let launchDelay: TimeInterval = 10
    /// How often the running app looks whether a check is due. Waking up often instead of
    /// sleeping a whole day keeps the schedule right across system sleep and clock changes.
    public static let pollInterval: TimeInterval = 60 * 60

    @Published public var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Self.enabledKey) }
    }

    @Published public private(set) var latestVersion: AppVersion?

    private let defaults: UserDefaults
    private let source: UpdateSource
    private let currentText: String
    private let now: () -> Date
    private let sleep: (TimeInterval) async throws -> Void
    private var loop: Task<Void, Never>?

    public init(
        defaults: UserDefaults = .standard,
        source: UpdateSource = WebFirstReleaseSource(),
        currentVersion: String = AppVersion.installedText,
        now: @escaping () -> Date = Date.init,
        sleep: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    ) {
        self.defaults = defaults
        self.source = source
        currentText = currentVersion
        self.now = now
        self.sleep = sleep
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        latestVersion = defaults.string(forKey: Self.latestVersionKey).flatMap(AppVersion.init)
    }

    /// The banner to show, or nil when the check is off or the installed version is not older.
    public var notice: UpdateNotice? {
        guard isEnabled, let latest = latestVersion, let current = AppVersion(currentText), current < latest else {
            return nil
        }
        return UpdateNotice(latest: latest.description, current: currentText)
    }

    /// Checks 10 seconds after launch, then whenever a day has passed since the last check
    /// or the last check was made by another app version.
    public func start() {
        guard loop == nil else { return }
        loop = Task { [weak self, sleep] in
            do {
                try await sleep(Self.launchDelay)
                while !Task.isCancelled {
                    await self?.checkIfDue()
                    try await sleep(Self.pollInterval)
                }
            } catch {}
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
    }

    public var isDue: Bool {
        guard defaults.string(forKey: Self.lastCheckVersionKey) == currentText else { return true }
        guard let last = defaults.object(forKey: Self.lastCheckKey) as? Date else { return true }
        let elapsed = now().timeIntervalSince(last)
        // A last check in the future means the clock was set back; waiting for it could take years.
        return elapsed < 0 || elapsed >= Self.interval
    }

    /// Asks for the latest release when the check is on and due. Failures change nothing in
    /// the window; the next attempt comes a day later.
    public func checkIfDue() async {
        guard isEnabled, isDue else { return }
        defaults.set(now(), forKey: Self.lastCheckKey)
        defaults.set(currentText, forKey: Self.lastCheckVersionKey)
        let answer = await source.answer()
        guard case .tag(let tag)? = try? answer.result.get(), let latest = AppVersion(tag) else {
            return
        }
        defaults.set(latest.description, forKey: Self.latestVersionKey)
        latestVersion = latest
    }
}
