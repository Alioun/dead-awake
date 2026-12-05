import Foundation
import MachO

/// Tells helper builds apart by the UUID the linker writes into the executable's Mach-O header.
/// The linker derives it from the linked code, so any change to the helper gives a new one;
/// signing leaves it untouched.
public enum HelperBuild {
    public static func executableURL(inBundle bundleURL: URL) -> URL {
        bundleURL.appendingPathComponent("Contents/MacOS/DeadAwakeHelper")
    }

    /// Reads the header the running image was loaded from, so a file replaced on disk later does not count.
    public static func identifier(ofImage header: UnsafeRawPointer) -> String? {
        let start = UnsafeRawBufferPointer(start: header, count: MemoryLayout<mach_header_64>.size)
        guard let commandsSize = commandsSize(in: start) else { return nil }
        return identifier(in: UnsafeRawBufferPointer(start: header, count: start.count + commandsSize))
    }

    /// From a universal file, the identifier of the slice for `cpuType`, by default the one this
    /// process runs as, since that is the slice launchd starts.
    public static func identifier(ofFile url: URL, cpuType: cpu_type_t = currentCPUType) -> String? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return data.withUnsafeBytes { bytes in
            guard let slice = slice(of: bytes, cpuType: cpuType) else { return identifier(in: bytes) }
            return identifier(in: UnsafeRawBufferPointer(rebasing: slice))
        }
    }

    public static var currentCPUType: cpu_type_t {
        #if arch(arm64)
        return CPU_TYPE_ARM64
        #else
        return CPU_TYPE_X86_64
        #endif
    }

    /// The bytes of the `cpuType` slice of a universal file; nil for any other file. The fat
    /// headers are big-endian.
    static func slice(of bytes: UnsafeRawBufferPointer, cpuType: cpu_type_t) -> Slice<UnsafeRawBufferPointer>? {
        func word(_ offset: Int) -> UInt32? {
            guard offset >= 0, offset + 4 <= bytes.count else { return nil }
            return UInt32(bigEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
        }
        func doubleWord(_ offset: Int) -> UInt64? {
            guard offset >= 0, offset + 8 <= bytes.count else { return nil }
            return UInt64(bigEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
        }
        guard let magic = word(0), magic == FAT_MAGIC || magic == FAT_MAGIC_64, let count = word(4) else { return nil }
        let is64 = magic == FAT_MAGIC_64
        let entrySize = is64 ? 32 : 20
        for index in 0..<Int(min(count, 64)) {
            let entry = 8 + index * entrySize
            guard let type = word(entry) else { return nil }
            guard cpu_type_t(bitPattern: type) == cpuType else { continue }
            let start: UInt64?
            let size: UInt64?
            if is64 {
                start = doubleWord(entry + 8)
                size = doubleWord(entry + 16)
            } else {
                start = word(entry + 8).map(UInt64.init)
                size = word(entry + 12).map(UInt64.init)
            }
            guard let start, let size, start <= UInt64(bytes.count), size <= UInt64(bytes.count) - start else { return nil }
            return bytes[Int(start)..<Int(start + size)]
        }
        return nil
    }

    /// A thin 64-bit Mach-O image; anything else has no identifier.
    static func identifier(in bytes: UnsafeRawBufferPointer) -> String? {
        guard let commandsSize = commandsSize(in: bytes) else { return nil }
        let headerSize = MemoryLayout<mach_header_64>.size
        let end = headerSize + commandsSize
        guard bytes.count >= end else { return nil }
        let count = bytes.loadUnaligned(fromByteOffset: 16, as: UInt32.self)
        var offset = headerSize
        for _ in 0..<count {
            guard offset + 8 <= end else { return nil }
            let command = bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
            let size = Int(bytes.loadUnaligned(fromByteOffset: offset + 4, as: UInt32.self))
            guard size >= 8, offset + size <= end else { return nil }
            if command == UInt32(LC_UUID) {
                guard size >= MemoryLayout<uuid_command>.size else { return nil }
                let uuid = bytes.loadUnaligned(fromByteOffset: offset + 8, as: uuid_t.self)
                return UUID(uuid: uuid).uuidString
            }
            offset += size
        }
        return nil
    }

    private static func commandsSize(in bytes: UnsafeRawBufferPointer) -> Int? {
        guard bytes.count >= MemoryLayout<mach_header_64>.size,
              bytes.loadUnaligned(as: UInt32.self) == MH_MAGIC_64 else { return nil }
        return Int(bytes.loadUnaligned(fromByteOffset: 20, as: UInt32.self))
    }
}
