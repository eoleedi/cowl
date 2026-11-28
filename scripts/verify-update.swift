// Verify with the public key embedded in Cowl, independently of the signing key.
import Foundation
import CryptoKit

do {
    guard CommandLine.arguments.count == 4,
          let key = Data(base64Encoded: CommandLine.arguments[1]),
          let signature = Data(base64Encoded: CommandLine.arguments[2]) else {
        throw NSError(domain: "CowlUpdate", code: 1)
    }
    let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: key)
    let archive = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3]))
    guard publicKey.isValidSignature(signature, for: archive) else {
        throw NSError(domain: "CowlUpdate", code: 2)
    }
} catch {
    fputs("Update archive signature does not match Cowl's public key.\n", stderr)
    exit(1)
}
