public enum HelperConstants {
    public static let appBundleIdentifier = "io.github.alioun.dead-awake"
    public static let helperIdentifier = "io.github.alioun.dead-awake.helper"
    public static let machServiceName = helperIdentifier
    public static let plistName = "\(helperIdentifier).plist"
    public static let teamIdentifier = "ZW984867UC"
    public static let protocolVersion = 13

    // Kept as single literals so the build script can read them back from the
    // compiled binaries and check the signatures against what is enforced.
    public static let appRequirement = "anchor apple generic and identifier \"io.github.alioun.dead-awake\" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"ZW984867UC\""
    public static let helperRequirement = "anchor apple generic and identifier \"io.github.alioun.dead-awake.helper\" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"ZW984867UC\""
}
