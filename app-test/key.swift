import CryptoKit
import Foundation

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for name in ["right", "wrong"] {
    let key = Curve25519.Signing.PrivateKey()
    let secret = folder.appendingPathComponent("\(name).secret")
    FileManager.default.createFile(atPath: secret.path, contents: Data(key.rawRepresentation.base64EncodedString().utf8), attributes: [.posixPermissions: 0o600])
    try Data(key.publicKey.rawRepresentation.base64EncodedString().utf8).write(to: folder.appendingPathComponent("\(name).public"))
}
