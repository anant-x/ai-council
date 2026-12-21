import Foundation
import CryptoKit
// Only the public key is printed; secret input is read from a private file.
guard CommandLine.arguments.count == 2,
      let raw = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8),
      let bytes = Data(base64Encoded: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
      bytes.count == 32,
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: bytes) else {
    fputs("Expected a 32-byte Sparkle private seed. Use the project's key setup script.\n", stderr); exit(1)
}
print(key.publicKey.rawRepresentation.base64EncodedString())
