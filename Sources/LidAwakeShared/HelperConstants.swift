public enum HelperConstants {
    public static let appBundleIdentifier = "io.github.alioun.dead-awake"
    public static let helperIdentifier = "io.github.alioun.dead-awake.helper"
    public static let machServiceName = helperIdentifier
    public static let plistName = "\(helperIdentifier).plist"
    public static let protocolVersion = 14

    // The builds are signed ad hoc, so the requirements name only the signing identifier.
    // Any process of the same user could sign itself with that identifier, which gives it
    // no more than the sudoers rule already gives every process of that user.
    // Kept as single literals so the build script can read them back from the
    // compiled binaries and check the signatures against what is enforced.
    public static let appRequirement = "identifier \"io.github.alioun.dead-awake\""
    public static let helperRequirement = "identifier \"io.github.alioun.dead-awake.helper\""
}
