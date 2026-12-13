// swift Tools/sign-update.swift keygen                   new key -> login keychain, prints the public key
// swift Tools/sign-update.swift sign <version> <dmg>     prints the signature for that version's .dmg
// Adapted from FakeID for Mac (MIT, see THIRD_PARTY.md).
import CryptoKit
import Foundation

func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }

func security(_ args: [String], stdin: String? = nil) -> String? {
    let p = Process(), out = Pipe(), input = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    p.arguments = args
    p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = input
    guard (try? p.run()) != nil else { return nil }
    if let stdin { input.fileHandleForWriting.write(Data((stdin + "\n").utf8)) }
    input.fileHandleForWriting.closeFile()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) : nil
}

let args = CommandLine.arguments
switch args.dropFirst().first {
case "keygen":
    if security(["find-generic-password", "-s", "brim-update-key"]) != nil { fail("The update key already exists.") }
    let key = Curve25519.Signing.PrivateKey()
    // On stdin, so the key never shows up in the process list.
    guard security(["-i"], stdin: "add-generic-password -a ed25519 -s brim-update-key -w \(key.rawRepresentation.base64EncodedString())") != nil
    else { fail("Couldn't save the update key.") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "sign":
    guard args.count == 4 else { fail("usage: sign <version> <dmg>") }
    guard let secret = security(["find-generic-password", "-s", "brim-update-key", "-w"]),
          let raw = Data(base64Encoded: secret), let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw)
    else { fail("No update key on this Mac. Run Tools/setup-signing.sh (or restore your backup).") }
    guard let dmg = try? Data(contentsOf: URL(fileURLWithPath: args[3])) else { fail("Can't read \(args[3])") }
    let hash = SHA256.hash(data: dmg).map { String(format: "%02x", $0) }.joined()
    // Must match UpdateSignature.message in UpdateChecker.swift.
    let message = Data("brim-update-v1\n\(args[2])\n\(hash)".utf8)
    print(try key.signature(for: message).base64EncodedString())
default:
    fail("usage: keygen | sign <version> <dmg>")
}
