import CryptoKit
import Foundation

// Public inputs only. The signed feed ends in a comment outside its signed prefix.
struct Check: Decodable {
    let key: String
    let path: String
    let length: Int
    let signature: String
}

// SHA-256 of the raw SUPublicEDKey in the published BarFold v0.4.0 ZIP.
let trustedKey = "cb0f028cdbb8176f1831ea3d3038885855b09d872914b71eaaf27f1e4b1ac737"

func pinnedKey(_ encoded: String) -> Data? {
    guard let raw = Data(base64Encoded: encoded),
          SHA256.hash(data: raw).map({ String(format: "%02x", $0) }).joined() == trustedKey else {
        return nil
    }
    return raw
}

if CommandLine.arguments.dropFirst().elementsEqual(["--check-key"]) {
    guard let encoded = readLine(), pinnedKey(encoded) != nil else {
        FileHandle.standardError.write(Data("Expected the Sparkle update key from BarFold v0.4.0.\n".utf8))
        exit(1)
    }
    exit(0)
}

do {
    let requests = try JSONDecoder().decode([Check].self, from: FileHandle.standardInput.readDataToEndOfFile())
    guard !requests.isEmpty else { exit(2) }
    for check in requests {
        guard let raw = pinnedKey(check.key),
              let signature = Data(base64Encoded: check.signature), signature.count == 64 else {
            FileHandle.standardError.write(Data("Unexpected Sparkle public key or signature.\n".utf8))
            exit(1)
        }
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: raw)
        let data = try Data(contentsOf: URL(fileURLWithPath: check.path))
        guard check.length > 0, check.length <= data.count,
              key.isValidSignature(signature, for: data.prefix(check.length)) else {
            FileHandle.standardError.write(Data("Invalid Sparkle signature: \(check.path)\n".utf8))
            exit(1)
        }
    }
} catch {
    FileHandle.standardError.write(Data("Unable to read Sparkle verification inputs.\n".utf8))
    exit(1)
}
