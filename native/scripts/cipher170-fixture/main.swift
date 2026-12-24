import Foundation
import JavaScriptCore

// Fixture harness for CipherSolver extraction (build 170).
// NOT part of the app target (native/scripts is outside the
// project.yml source glob). Run on a Mac / simulator host:
//
//   cd native/scripts/cipher170-fixture
//   swiftc ../../THEMIS/CipherSolver.swift \
//          ../../THEMIS/PlaybackRoute.swift main.swift -o fixture
//   ./fixture fixture-classic.js ABCDEFGHIJ HGFEACBD abc123 321cbax
//   ./fixture fixture-decl.js ABC CBA abc bcd
//   ./fixture fixture-arrow.js ABC CBA abc abcz
//
// Exit 0 = extraction found decipher+n and both transforms match.

let args = CommandLine.arguments
guard args.count == 6,
      let js = try? String(contentsOfFile: args[1], encoding: .utf8) else {
    FileHandle.standardError.write(Data("usage: fixture <player.js> <sigIn> <sigOut> <nIn> <nOut>\n".utf8))
    exit(2)
}
guard let bundle = CipherSolver.extractBundle(playerJS: js, playerId: "fixture", jsURL: "fixture") else {
    print("FAIL extraction returned nil")
    exit(1)
}
print("extracted decipher=\(bundle.hasDecipher) n=\(bundle.hasN) sourceBytes=\(bundle.source.count)")
guard bundle.hasDecipher, bundle.hasN, let context = JSContext() else {
    print("FAIL missing decipher or n")
    exit(1)
}
var failed = false
context.exceptionHandler = { _, value in
    failed = true
    print("JS exception: \(value?.toString() ?? "?")")
}
context.evaluateScript(bundle.source)
func call(_ name: String, _ input: String) -> String? {
    guard !failed, let fn = context.objectForKeyedSubscript(name),
          !fn.isUndefined, let out = fn.call(withArguments: [input]),
          out.isString else { return nil }
    let value: String = out.toString()
    return value
}
let sigOut = call("__themisDecipher", args[2])
let nOut = call("__themisN", args[4])
print("decipher(\(args[2])) = \(sigOut ?? "nil") expected \(args[3])")
print("n(\(args[4])) = \(nOut ?? "nil") expected \(args[5])")
if sigOut == args[3], nOut == args[5] {
    print("PASS")
} else {
    print("FAIL mismatch")
    exit(1)
}
