import XCTest
import LidAwakeShared

final class RequirementTests: XCTestCase {
    func testRequirementsNameOnlyTheIdentifier() {
        XCTAssertEqual(HelperConstants.appRequirement, "identifier \"io.github.alioun.dead-awake\"")
        XCTAssertEqual(HelperConstants.helperRequirement, "identifier \"io.github.alioun.dead-awake.helper\"")
    }

    func testRequirementsCompile() {
        for text in [HelperConstants.appRequirement, HelperConstants.helperRequirement] {
            var requirement: SecRequirement?
            XCTAssertEqual(SecRequirementCreateWithString(text as CFString, [], &requirement), errSecSuccess, text)
        }
    }

    func testIdentifiers() {
        XCTAssertEqual(HelperConstants.machServiceName, "io.github.alioun.dead-awake.helper")
        XCTAssertEqual(HelperConstants.plistName, "io.github.alioun.dead-awake.helper.plist")
        XCTAssertEqual(HelperConstants.protocolVersion, 14)
    }
}
