import Foundation
import IOKit

public protocol LidStateReading {
    func isClosed() -> Bool
}

/// Reads AppleClamshellState from IOPMrootDomain, which any user may read.
/// A lid that cannot be read counts as open.
public struct IOKitLidState: LidStateReading {
    public init() {}

    public func isClosed() -> Bool {
        let rootDomain = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard rootDomain != 0 else { return false }
        defer { IOObjectRelease(rootDomain) }
        return Self.isClosed(rootDomain)
    }

    public static func isClosed(_ rootDomain: io_service_t) -> Bool {
        let value = IORegistryEntryCreateCFProperty(rootDomain, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
        return (value?.takeRetainedValue() as? Bool) ?? false
    }
}
