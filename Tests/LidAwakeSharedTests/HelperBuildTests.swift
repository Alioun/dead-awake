import MachO
import XCTest
@testable import LidAwakeShared

final class HelperBuildTests: XCTestCase {
    private let uuid = UUID(uuidString: "F4D918E0-19F0-37D9-98D2-48832296B323")!

    private func image(commands: [(UInt32, [UInt8])], magic: UInt32 = MH_MAGIC_64) -> [UInt8] {
        var body: [UInt8] = []
        for (command, payload) in commands {
            body += le(command) + le(UInt32(8 + payload.count)) + payload
        }
        let header = le(magic) + le(UInt32(0)) + le(UInt32(0)) + le(UInt32(MH_EXECUTE))
            + le(UInt32(commands.count)) + le(UInt32(body.count)) + le(UInt32(0)) + le(UInt32(0))
        return header + body
    }

    private func le(_ value: UInt32) -> [UInt8] {
        withUnsafeBytes(of: value.littleEndian, Array.init)
    }

    private var uuidPayload: [UInt8] {
        withUnsafeBytes(of: uuid.uuid, Array.init)
    }

    private func identifier(_ bytes: [UInt8]) -> String? {
        bytes.withUnsafeBytes { HelperBuild.identifier(in: $0) }
    }

    func testReadsTheUUIDAfterOtherCommands() {
        let bytes = image(commands: [(UInt32(LC_SYMTAB), Array(repeating: 0, count: 16)), (UInt32(LC_UUID), uuidPayload)])
        XCTAssertEqual(identifier(bytes), uuid.uuidString)
    }

    func testNoUUIDCommand() {
        XCTAssertNil(identifier(image(commands: [(UInt32(LC_SYMTAB), Array(repeating: 0, count: 16))])))
    }

    func testOnlyThin64BitImages() {
        XCTAssertNil(identifier(image(commands: [(UInt32(LC_UUID), uuidPayload)], magic: FAT_CIGAM)))
        XCTAssertNil(identifier(Array("#!/bin/sh\necho not a binary\n".utf8)))
        XCTAssertNil(identifier([]))
    }

    func testTruncatedCommands() {
        let bytes = image(commands: [(UInt32(LC_UUID), uuidPayload)])
        XCTAssertNil(identifier(Array(bytes.dropLast(4))))
    }

    private func be(_ value: UInt32) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian, Array.init)
    }

    private func be(_ value: UInt64) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian, Array.init)
    }

    /// A universal file with an arm64 and an x86_64 slice, each with its own UUID.
    private func universal(arm: UUID, intel: UUID, wide: Bool = false) -> [UInt8] {
        let slices = [
            (CPU_TYPE_ARM64, image(commands: [(UInt32(LC_UUID), withUnsafeBytes(of: arm.uuid, Array.init))])),
            (CPU_TYPE_X86_64, image(commands: [(UInt32(LC_UUID), withUnsafeBytes(of: intel.uuid, Array.init))])),
        ]
        let entrySize = wide ? 32 : 20
        var offset = 8 + slices.count * entrySize
        var header = be(wide ? FAT_MAGIC_64 : FAT_MAGIC) + be(UInt32(slices.count))
        var body: [UInt8] = []
        for (type, slice) in slices {
            let typeBytes = be(UInt32(bitPattern: type)) + be(UInt32(0))
            if wide {
                header += typeBytes + be(UInt64(offset)) + be(UInt64(slice.count)) + be(UInt32(0)) + be(UInt32(0))
            } else {
                header += typeBytes + be(UInt32(offset)) + be(UInt32(slice.count)) + be(UInt32(0))
            }
            body += slice
            offset += slice.count
        }
        return header + body
    }

    private func identifierOfFile(_ bytes: [UInt8], cpuType: cpu_type_t) throws -> String? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("HelperBuildTests-\(UUID().uuidString)")
        try Data(bytes).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return HelperBuild.identifier(ofFile: file, cpuType: cpuType)
    }

    func testUniversalFileGivesTheSliceOfTheAskedArchitecture() throws {
        let arm = UUID()
        let intel = UUID()
        for wide in [false, true] {
            let bytes = universal(arm: arm, intel: intel, wide: wide)
            XCTAssertEqual(try identifierOfFile(bytes, cpuType: CPU_TYPE_ARM64), arm.uuidString, "wide: \(wide)")
            XCTAssertEqual(try identifierOfFile(bytes, cpuType: CPU_TYPE_X86_64), intel.uuidString, "wide: \(wide)")
            XCTAssertNil(try identifierOfFile(bytes, cpuType: CPU_TYPE_ARM), "wide: \(wide)")
        }
    }

    func testUniversalFileWithASliceOutsideTheFileHasNoIdentifier() throws {
        let bytes = universal(arm: UUID(), intel: UUID())
        XCTAssertNil(try identifierOfFile(Array(bytes.dropLast(8)), cpuType: CPU_TYPE_X86_64))
    }

    func testThinFileIgnoresTheArchitecture() throws {
        let bytes = image(commands: [(UInt32(LC_UUID), uuidPayload)])
        XCTAssertEqual(try identifierOfFile(bytes, cpuType: CPU_TYPE_X86_64), uuid.uuidString)
    }

    func testMissingFile() {
        XCTAssertNil(HelperBuild.identifier(ofFile: URL(fileURLWithPath: "/nonexistent/LidAwakeHelper")))
    }

    func testRunningImageMatchesItsFile() throws {
        let file = try XCTUnwrap(Bundle(for: Self.self).executableURL)
        let running = HelperBuild.identifier(ofImage: #dsohandle)
        XCTAssertNotNil(running)
        XCTAssertEqual(running, HelperBuild.identifier(ofFile: file))
    }

    func testExecutableURL() {
        XCTAssertEqual(
            HelperBuild.executableURL(inBundle: URL(fileURLWithPath: "/Applications/Dead Awake.app")).path,
            "/Applications/Dead Awake.app/Contents/MacOS/DeadAwakeHelper"
        )
    }
}
