// Ed25519 key helper for Sparkle's EdDSA signatures, with no keychain involved.
// Ported from kairyu/anyway-connect.
//
//   swift scripts/sparkle-key.swift public-key < seed
//       Reads the private key (base64 of the 32-byte seed, the format `generate_keys -x`
//       exports) on stdin and prints the matching base64 public key. The publish job
//       uses it to prove SPARKLE_ED_PRIVATE_KEY belongs to the SUPublicEDKey in the app.
//
//   swift scripts/sparkle-key.swift generate <seed-file> <pub-file>
//       Writes a key pair, both files mode 0600. Used for the real key too (see
//       docs/RELEASING.md): store the seed as a GitHub secret, commit the public key,
//       then delete the seed file.
//
// Key material is never printed: errors describe the input's shape, not its content.

import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

/// Creates the file with mode 0600 from the start, so the key is never readable by
/// anyone else, even briefly.
func writePrivate(_ text: String, to path: String) {
    let fm = FileManager.default
    if fm.fileExists(atPath: path) {
        do { try fm.removeItem(atPath: path) } catch { fail("could not replace \(path): \(error.localizedDescription)") }
    }
    guard fm.createFile(atPath: path, contents: Data((text + "\n").utf8),
                        attributes: [.posixPermissions: 0o600]) else {
        fail("could not write \(path)")
    }
}

let args = CommandLine.arguments.dropFirst()
switch args.first {
case "public-key" where args.count == 1:
    let input = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard let seed = Data(base64Encoded: input) else {
        fail("SPARKLE_ED_PRIVATE_KEY is not base64")
    }
    guard seed.count == 32 else {
        fail("expected base64 of a 32-byte Ed25519 seed, got \(seed.count) bytes")
    }
    guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else {
        fail("SPARKLE_ED_PRIVATE_KEY is not a valid Ed25519 seed")
    }
    print(key.publicKey.rawRepresentation.base64EncodedString())

case "generate" where args.count == 3:
    let a = Array(args)
    let key = Curve25519.Signing.PrivateKey()
    writePrivate(key.rawRepresentation.base64EncodedString(), to: a[1])
    writePrivate(key.publicKey.rawRepresentation.base64EncodedString(), to: a[2])

default:
    fail("usage: sparkle-key.swift public-key < seed | generate <seed-file> <pub-file>")
}
