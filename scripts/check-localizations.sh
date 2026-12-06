#!/bin/bash
set -euo pipefail

# Checks that every localizable string in Sources/ has an entry in each
# Resources/<language>.lproj/Localizable.strings, and that no entry is stale.
# The compiler lists the strings, so implicit LocalizedStringKey and
# String.LocalizationValue literals are found the same way as at run time.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

STRINGS_DIR="$(mktemp -d)"
trap 'rm -rf "$STRINGS_DIR"' EXIT

# The command line tool reads the app's tables too, so its strings count as well.
for PRODUCT in LidAwake LidAwakeCLI; do
    swift build --scratch-path .build/localizations --product "$PRODUCT" \
        -Xswiftc -emit-localized-strings \
        -Xswiftc -emit-localized-strings-path -Xswiftc "$STRINGS_DIR" >/dev/null
done

for TABLE in Resources/*.lproj/Localizable.strings; do
    plutil -lint -s "$TABLE"
done

swift - "$STRINGS_DIR" Resources/*.lproj/Localizable.strings <<'EOF'
import Foundation

let arguments = CommandLine.arguments.dropFirst()
let stringsDir = URL(fileURLWithPath: arguments.first!)

var sourceKeys = Set<String>()
for file in try FileManager.default.contentsOfDirectory(at: stringsDir, includingPropertiesForKeys: nil)
where file.pathExtension == "stringsdata" {
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    let tables = json["tables"] as? [String: [[String: Any]]] ?? [:]
    for (name, entries) in tables {
        guard name == "Localizable" else {
            print("ERROR: \(file.lastPathComponent) uses table \(name)")
            exit(1)
        }
        sourceKeys.formUnion(entries.compactMap { $0["key"] as? String })
    }
}
// Shortcuts looks up a Shortcuts action's summary with ${name} in place of each parameter. The
// compiler does not list these strings, so they are read from the Summary("…") calls.
let summaryCall = try NSRegularExpression(pattern: #"Summary\("((?:[^"\\]|\\.)*)"\)"#)
let parameter = try NSRegularExpression(pattern: #"\\\(\\\.\$(\w+)\)"#)
for case let path as String in FileManager.default.enumerator(atPath: "Sources")! where path.hasSuffix(".swift") {
    let text = try String(contentsOfFile: "Sources/" + path, encoding: .utf8)
    for match in summaryCall.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
        let literal = String(text[Range(match.range(at: 1), in: text)!])
        let range = NSRange(literal.startIndex..., in: literal)
        sourceKeys.insert(parameter.stringByReplacingMatches(in: literal, range: range, withTemplate: "\\${$1}"))
    }
}
guard !sourceKeys.isEmpty else {
    print("ERROR: the compiler reported no localizable strings")
    exit(1)
}

var failed = false
for path in arguments.dropFirst() {
    let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: URL(fileURLWithPath: path)), format: nil)
    let keys = Set((plist as! [String: String]).keys)
    for key in sourceKeys.subtracting(keys).sorted() {
        print("MISSING in \(path): \(key)")
        failed = true
    }
    for key in keys.subtracting(sourceKeys).sorted() {
        print("STALE in \(path): \(key)")
        failed = true
    }
}
if failed { exit(1) }
print("\(sourceKeys.count) localizable strings in Sources/, all present in \(arguments.count - 1) tables")
EOF
